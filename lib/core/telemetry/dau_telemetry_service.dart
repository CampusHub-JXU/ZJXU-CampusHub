import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

/// 匿名日活统计服务（默认开启，保留用户选择）。
///
/// 隐私边界：
/// - 使用与校园会话完全隔离的独立 [Dio] 实例，不携带任何教务 / CAS Cookie；
/// - 仅在本地生成随机安装密钥，并按 `Asia/Shanghai` 日期派生每日变化的
///   匿名哈希令牌（`sha256("campushub-dau-v1:<secret>:<day>")`），同一自然日内
///   最多成功上报一次，不采集学号、账号、硬件标识、位置或页面行为；
/// - 关闭授权后立即清除本地随机密钥与上报日期记录并停止上报。
class DauTelemetryService extends ChangeNotifier {
  DauTelemetryService({
    Dio? dio,
    String? endpointUrl,
    DateTime Function()? clock,
    Future<String> Function()? versionProvider,
  }) : _dio = dio ?? _createIsolatedDio(),
       _endpointUrl = endpointUrl ?? AppConfig.telemetryEndpointUrl,
       _clock = clock ?? DateTime.now,
       _versionProvider = versionProvider ?? _defaultVersionProvider;

  static final DauTelemetryService instance = DauTelemetryService();

  static const enabledStorageKey = 'dau_telemetry_enabled_v1';
  static const secretStorageKey = 'dau_telemetry_secret_v1';
  static const lastDayStorageKey = 'dau_telemetry_last_day_v1';
  static const promptHandledStorageKey = 'dau_telemetry_prompt_handled_v1';

  final Dio _dio;
  final String _endpointUrl;
  final DateTime Function() _clock;
  final Future<String> Function() _versionProvider;

  bool _loaded = false;
  bool _enabled = false;
  bool _promptHandled = false;
  String? _lastReportedDay;
  Future<void>? _inFlightReport;

  bool get isLoaded => _loaded;
  bool get enabled => _enabled;
  bool get shouldShowConsentPrompt => _loaded && !_promptHandled && !_enabled;

  @visibleForTesting
  String? get lastReportedDay => _lastReportedDay;

  static Dio _createIsolatedDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        sendTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 8),
        headers: const {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      ),
    );
  }

  static Future<String> _defaultVersionProvider() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return 'unknown';
    }
  }

  /// 将时刻转换为 `Asia/Shanghai`（UTC+8）日期字符串 `YYYY-MM-DD`。
  static String shanghaiDateString(DateTime dateTime) {
    final shanghai = dateTime.toUtc().add(const Duration(hours: 8));
    final y = shanghai.year.toString().padLeft(4, '0');
    final m = shanghai.month.toString().padLeft(2, '0');
    final d = shanghai.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// 基于本地安装随机密钥与日期派生每日变化的匿名令牌（64 位小写 hex）。
  static String deriveDailyToken(String secret, String day) {
    return sha256
        .convert(utf8.encode('campushub-dau-v1:$secret:$day'))
        .toString();
  }

  static String _generateSecret() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
  }

  @visibleForTesting
  void debugReset() {
    _loaded = false;
    _enabled = false;
    _promptHandled = false;
    _lastReportedDay = null;
    _inFlightReport = null;
  }

  static bool _readEnabled(SharedPreferences prefs) =>
      prefs.getBool(enabledStorageKey) ?? true;

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final nextEnabled = _readEnabled(prefs);
      final nextPromptHandled = prefs.getBool(promptHandledStorageKey) ?? false;
      final nextLastDay = prefs.getString(lastDayStorageKey);
      final changed =
          !_loaded ||
          _enabled != nextEnabled ||
          _promptHandled != nextPromptHandled ||
          _lastReportedDay != nextLastDay;
      _enabled = nextEnabled;
      _promptHandled = nextPromptHandled;
      _lastReportedDay = nextLastDay;
      _loaded = true;
      if (changed) notifyListeners();
    } catch (_) {
      _loaded = true;
    }
  }

  Future<void> markPromptHandled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(promptHandledStorageKey, true);
      _promptHandled = true;
    } catch (_) {
      // ignore storage errors
    }
  }

  Future<void> respondToConsentPrompt(bool allow) async {
    await markPromptHandled();
    await setEnabled(allow);
  }

  Future<void> setEnabled(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final written = await prefs.setBool(enabledStorageKey, value);
      if (!written) return;
      await prefs.setBool(promptHandledStorageKey, true);
      _promptHandled = true;
      if (!value) {
        await prefs.remove(secretStorageKey);
        await prefs.remove(lastDayStorageKey);
        _lastReportedDay = null;
      }
      final changed = !_loaded || _enabled != value;
      _enabled = value;
      _loaded = true;
      if (changed) notifyListeners();
      if (value) {
        unawaited(reportIfNeeded());
      }
    } catch (_) {
      // 遥测状态写入失败不影响正常使用。
    }
  }

  Future<void> reportIfNeeded() {
    if (!_loaded || !_enabled) return Future<void>.value();
    final existing = _inFlightReport;
    if (existing != null) return existing;
    final future = _reportOnce().whenComplete(() {
      _inFlightReport = null;
    });
    _inFlightReport = future;
    return future;
  }

  Future<void> _reportOnce() async {
    try {
      if (!_enabled) return;
      final today = shanghaiDateString(_clock());
      if (_lastReportedDay == today) return;

      final prefs = await SharedPreferences.getInstance();
      if (!_readEnabled(prefs)) return;
      if (prefs.getString(lastDayStorageKey) == today) {
        _lastReportedDay = today;
        return;
      }

      var secret = prefs.getString(secretStorageKey);
      if (secret == null || secret.isEmpty) {
        secret = _generateSecret();
        final saved = await prefs.setString(secretStorageKey, secret);
        if (!saved) return;
      }

      final dailyToken = deriveDailyToken(secret, today);
      final appVersion = await _versionProvider();
      if (!_enabled) return;
      final response = await _dio.post<Object?>(
        _endpointUrl,
        data: <String, Object?>{
          'day': today,
          'dailyToken': dailyToken,
          'appVersion': appVersion,
          'platform': defaultTargetPlatform.name,
        },
        options: Options(headers: const {'X-App-Client': 'jxu-campushub'}),
      );

      final statusCode = response.statusCode ?? 0;
      if (statusCode >= 200 && statusCode < 300) {
        await prefs.setString(lastDayStorageKey, today);
        _lastReportedDay = today;
      }
    } catch (_) {
      // 静默忽略网络或本地存储异常，不打扰用户。
    }
  }
}
