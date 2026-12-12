import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../network/campus_network_diagnostics.dart';
import 'request_trace.dart';

import 'log_models.dart';
export 'log_models.dart';

part 'log_redaction.dart';
part 'minimal_diagnostic_store.dart';
part 'diagnostic_report.dart';
part 'daily_log_store.dart';

class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  static const int _bufferCapacity = 500;
  static const String _prefsEnabledKey = 'app_logger_enabled';
  static const String _prefsMinLevelKey = 'app_logger_min_level';
  static const String _prefsEnabledCategoriesKey =
      'app_logger_enabled_categories';
  static const String _prefsWebviewConsoleKey = 'app_logger_webview_console';
  static const String _prefsWebviewLifecycleKey =
      'app_logger_webview_lifecycle';
  static const String _prefsNetworkVerboseKey = 'app_logger_network_verbose';

  /// Release 构建的完整诊断日志开关（默认关闭）。Debug 构建始终记录。
  static const String _prefsDiagnosticCaptureKey =
      'app_logger_diagnostic_capture';
  static const String _prefsLaunchGenerationKey =
      'app_logger_launch_generation';
  static const String _prefsLastStartupStageKey =
      'app_logger_last_startup_stage';
  static const String _prefsLastRecordedExitKey =
      'app_logger_last_recorded_exit';

  /// Release 默认启用的最小持久化诊断轨迹上限：2 个 64KB 轮转文件（共 128KB）。
  static const int minimalDiagMaxFileBytes = 64 * 1024;

  /// 待落盘最小轨迹行上限；超出后丢弃最旧行并计入 [droppedMinimalEvents]。
  static const int maxPendingMinimalLines = 300;

  /// 单条 error / stackTrace 文本进入脱敏前的长度上限，避免巨大输入
  /// 拖慢日志路径。
  static const int _maxErrorTextChars = 4 * 1024;
  static const int _maxStackTraceChars = 8 * 1024;
  static const MethodChannel _exitInfoChannel = MethodChannel(
    'edu.zjxu.jxucampushub/app_exit_info',
  );

  final ListQueue<LogEntry> _buffer = ListQueue<LogEntry>(_bufferCapacity);

  /// 认证诊断轨迹容量：release 包也记录，只在内存（进程被杀即丢），不落盘。
  static const int authTrailCapacity = 300;

  /// 认证轨迹：不受 kDebugMode / 调试日志开关 / 最低级别影响，只收 auth 类
  /// info 及以上，与主缓冲一样经 [_scrub] 脱敏，且不保留堆栈。用于 release
  /// 真机复现登录问题后由用户手动复制导出。
  final ListQueue<LogEntry> _authTrail = ListQueue<LogEntry>(authTrailCapacity);

  final ValueNotifier<bool> loggingEnabled = ValueNotifier<bool>(true);

  /// 用户是否要求在本机保留完整诊断日志（网络 / UI / 启动等）。
  ///
  /// **仅 Release / Profile 需要**：Debug 构建无论如何都会记录（受
  /// [loggingEnabled] 控制）。开启后日志会写入应用私有目录的按日文件，
  /// 保留 3 天；导出入口在「关于 → 诊断」。
  final ValueNotifier<bool> diagnosticCapture = ValueNotifier<bool>(false);

  /// 当前是否实际记录完整诊断日志（Debug 始终为 true）。
  bool get diagnosticCaptureActive => kDebugMode || diagnosticCapture.value;
  final ValueNotifier<LogConfig> config = ValueNotifier<LogConfig>(
    const LogConfig.defaults(),
  );

  var _daily = _DailyLogStore();
  var _minimal = _MinimalDiagnosticStore();
  bool get minimalDiagnosticsReady => _minimal.minimalDiagnosticsReady;
  SharedPreferences? _prefs;
  bool _initialized = false;

  int _launchGeneration = 0;
  int? _previousLaunchGeneration;
  String? _lastStartupStage;
  String? _previousStartupStage;
  AndroidExitInfo? _latestExitInfo;

  @visibleForTesting
  Future<Directory> Function()? debugDirectoryProvider;

  @visibleForTesting
  Future<Map<Object?, Object?>?> Function()? debugExitInfoFetcher;

  @visibleForTesting
  bool? debugIsAndroidOverride;

  int get launchGeneration => _launchGeneration;
  int? get previousLaunchGeneration => _previousLaunchGeneration;
  String? get lastStartupStage => _lastStartupStage;
  String? get previousStartupStage => _previousStartupStage;
  AndroidExitInfo? get latestExitInfo => _latestExitInfo;

  /// 因队列溢出或连续重复错误合并而丢弃的最小轨迹事件累计计数。
  @visibleForTesting
  int get droppedMinimalEvents => _minimal._droppedMinimalEvents;

  /// 当前待落盘的最小轨迹行数（上限 [maxPendingMinimalLines]）。
  @visibleForTesting
  int get pendingMinimalLineCount => _minimal._pendingMinimalLines.length;

  Future<void> init({bool background = false}) async {
    if (_initialized) return;
    _initialized = true;

    _prefs = await SharedPreferences.getInstance();
    final prefs = _prefs!;
    loggingEnabled.value = prefs.getBool(_prefsEnabledKey) ?? true;
    config.value = LogConfig(
      minimumLevel: _parseLevel(
        prefs.getString(_prefsMinLevelKey),
        fallback: const LogConfig.defaults().minimumLevel,
      ),
      enabledCategories: _parseCategories(
        prefs.getStringList(_prefsEnabledCategoriesKey),
      ),
      webviewConsoleEnabled:
          prefs.getBool(_prefsWebviewConsoleKey) ??
          const LogConfig.defaults().webviewConsoleEnabled,
      webviewLifecycleEnabled:
          prefs.getBool(_prefsWebviewLifecycleKey) ??
          const LogConfig.defaults().webviewLifecycleEnabled,
      networkVerboseEnabled:
          prefs.getBool(_prefsNetworkVerboseKey) ??
          const LogConfig.defaults().networkVerboseEnabled,
    );

    diagnosticCapture.value =
        prefs.getBool(_prefsDiagnosticCaptureKey) ?? false;

    if (!background) {
      _previousLaunchGeneration = prefs.getInt(_prefsLaunchGenerationKey);
      _previousStartupStage = prefs.getString(_prefsLastStartupStageKey);
      _launchGeneration = (_previousLaunchGeneration ?? 0) + 1;
      _lastStartupStage = 'logger_init';
      await prefs.setInt(_prefsLaunchGenerationKey, _launchGeneration);
      await prefs.setString(_prefsLastStartupStageKey, _lastStartupStage!);
    }

    await _minimal.prepare(_launchGeneration, debugDirectoryProvider);
    if (diagnosticCaptureActive) {
      await _daily.prepare(debugDirectoryProvider);
    }

    final buildMode = kReleaseMode
        ? 'release'
        : kProfileMode
        ? 'profile'
        : 'debug';
    recordMinimalEvent(
      background ? 'background_init' : 'launch_start',
      stage: _lastStartupStage,
      status: 'build=$buildMode',
    );
    // 不阻塞首帧关键路径等文件落盘：launch_start 已入有界队列，
    // 批量定时器与后续 flush 会持久化；上次代际/阶段信息在
    // SharedPreferences 与诊断报告的环境区中仍可见。
    unawaited(flushMinimalDiagnostics());
  }

  /// 开启/关闭 Release 完整诊断日志。Debug 构建始终记录，此开关无害。
  Future<void> setDiagnosticCapture(bool value) async {
    if (diagnosticCapture.value == value) return;
    diagnosticCapture.value = value;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setBool(_prefsDiagnosticCaptureKey, value);
    if (value) {
      await _daily.prepare(debugDirectoryProvider);
      log(LogLevel.info, LogCategory.bootstrap, '完整诊断日志采集已开启', force: true);
    } else {
      log(LogLevel.info, LogCategory.bootstrap, '完整诊断日志采集已关闭', force: true);
      if (!kDebugMode) _daily._logDir = null;
    }
  }

  Future<void> setEnabled(bool value) async {
    loggingEnabled.value = value;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setBool(_prefsEnabledKey, value);
  }

  Future<void> updateConfig(LogConfig nextConfig) async {
    config.value = nextConfig;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setString(_prefsMinLevelKey, nextConfig.minimumLevel.name);
    await prefs.setStringList(
      _prefsEnabledCategoriesKey,
      nextConfig.enabledCategories.map((category) => category.name).toList(),
    );
    await prefs.setBool(
      _prefsWebviewConsoleKey,
      nextConfig.webviewConsoleEnabled,
    );
    await prefs.setBool(
      _prefsWebviewLifecycleKey,
      nextConfig.webviewLifecycleEnabled,
    );
    await prefs.setBool(
      _prefsNetworkVerboseKey,
      nextConfig.networkVerboseEnabled,
    );
  }

  List<LogEntry> get entries => List<LogEntry>.unmodifiable(_buffer.toList());

  List<LogEntry> get authTrail =>
      List<LogEntry>.unmodifiable(_authTrail.toList());

  /// 认证轨迹的纯文本导出（已脱敏）。
  String formatAuthTrail() {
    if (_authTrail.isEmpty) return '（本次启动后暂无认证日志）';
    return _authTrail.map((entry) => entry.formatted).join('\n');
  }

  Future<String> buildDiagnosticReport({String appVersion = 'unknown'}) =>
      _buildDiagnosticReport(appVersion: appVersion);

  String formatDiagnosticReport({String appVersion = 'unknown'}) =>
      _formatDiagnosticReport(appVersion: appVersion);

  void debug(String message) {
    log(LogLevel.debug, LogCategory.general, message);
  }

  void info(String message) {
    log(LogLevel.info, LogCategory.general, message);
  }

  void warn(String message) {
    log(LogLevel.warn, LogCategory.general, message);
  }

  void log(
    LogLevel level,
    LogCategory category,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    bool force = false,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
  }) {
    final isAuthTrailEntry =
        category == LogCategory.auth && level.index >= LogLevel.info.index;
    if (isAuthTrailEntry || force || level == LogLevel.error) {
      // 最小轨迹只写结构化允许字段；message / error 文本 / 堆栈摘要
      // 一律不进入 always-on 落盘文件（完整脱敏日志仅在
      // diagnosticCaptureActive 时写入按日文件）。
      recordMinimalEvent(
        isAuthTrailEntry
            ? 'auth_log'
            : (category == LogCategory.ui && force
                  ? 'uncaught_or_ui_error'
                  : 'critical_log'),
        level: level,
        triggerSource: triggerSource,
        domain: domain ?? (isAuthTrailEntry ? 'auth' : category.name),
        correlationId: correlationId,
        networkGeneration: networkGeneration,
        retryCount: retryCount,
        failureStage: failureStage,
        exceptionType: exceptionType ?? error?.runtimeType.toString(),
        flushImmediately: force || level == LogLevel.error,
      );
    }

    // Debug 构建始终记录；Release / Profile 仅在用户开启完整诊断日志时记录。
    // force（未捕获异常等）在任何构建都保留。
    final capture =
        force ||
        (diagnosticCaptureActive &&
            loggingEnabled.value &&
            _shouldLog(level, category, config.value));
    if (!capture && !isAuthTrailEntry) return;

    final timestamp = DateTime.now();
    LogEntry createEntry({String? stackTrace}) => LogEntry(
      stackTrace: stackTrace,
      timestamp: timestamp,
      level: level,
      category: category,
      message: _scrub(message),
      // 先限长再脱敏：深层嵌套堆栈或超大异常消息不拖慢日志路径。
      error: error == null
          ? null
          : _scrub(_boundedText('$error', _maxErrorTextChars)),
      triggerSource: _scrubStructuredField(triggerSource),
      domain: _scrubStructuredField(domain),
      correlationId: _scrubStructuredField(correlationId),
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: _scrubStructuredField(failureStage),
      exceptionType: _scrubStructuredField(
        exceptionType ?? error?.runtimeType.toString(),
      ),
    );

    final entry = createEntry(
      stackTrace: !capture || stackTrace == null
          ? null
          : _scrub(_boundedText('$stackTrace', _maxStackTraceChars)),
    );
    if (isAuthTrailEntry) {
      if (_authTrail.length >= authTrailCapacity) _authTrail.removeFirst();
      _authTrail.addLast(entry.stackTrace == null ? entry : createEntry());
    }
    if (!capture) return;
    if (_buffer.length >= _bufferCapacity) {
      _buffer.removeFirst();
    }
    _buffer.addLast(entry);

    debugPrint(entry.formatted);
    unawaited(_daily._appendToFile(entry));
  }

  /// 记录启动关键阶段（同步写入内存队列，异步持久化阶段名与最小轨迹）。
  Future<void> recordStartupStage(String stage) async {
    final cleanStage = _scrub(_singleLine(stage)).trim();
    if (cleanStage.isEmpty) return;
    _lastStartupStage = cleanStage;
    recordMinimalEvent('startup_stage', stage: cleanStage);
    final prefs = _prefs;
    if (prefs != null) {
      try {
        await prefs.setString(_prefsLastStartupStageKey, cleanStage);
      } catch (_) {
        // Best-effort persistence.
      }
    }
  }

  /// 记录认证状态转移（即使 Release 关闭完整采集也进入本地最小诊断轨迹）。
  ///
  /// 状态与修订号映射为允许字段 `status` / `revision`；不再接受自由文本
  /// detail，最小轨迹不落盘任何任意散文。
  void recordAuthTransition({
    required String domain,
    required String state,
    int? revision,
    String? triggerSource,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
    LogLevel level = LogLevel.info,
  }) {
    recordMinimalEvent(
      'auth_transition',
      level: level,
      domain: domain,
      triggerSource: triggerSource,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
      status: state,
      revision: revision,
      flushImmediately: level == LogLevel.error || failureStage != null,
    );
  }

  /// 记录结构化最小诊断事件（只含允许字段、异步批量写盘、轮转上限
  /// 2x64KB）。待落盘队列有界（[maxPendingMinimalLines]）：溢出丢弃最旧行，
  /// 连续重复的 error 事件合并为一条；两者都计入 [droppedMinimalEvents]，
  /// 落盘时以 `event=minimal_events_dropped` 标记行体现。
  void recordMinimalEvent(
    String event, {
    LogLevel level = LogLevel.info,
    String? stage,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
    String? status,
    int? revision,
    bool flushImmediately = false,
  }) {
    _minimal.recordMinimalEvent(
      event,
      level: level,
      stage: stage,
      triggerSource: triggerSource,
      domain: domain,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
      status: status,
      revision: revision,
      flushImmediately: flushImmediately,
    );
  }

  /// 读取并记录 Android 11+ 最近一次进程退出信息（`ApplicationExitInfo`）。
  Future<AndroidExitInfo?> collectAndRecordExitInfo() async {
    final isAndroid = debugIsAndroidOverride ?? Platform.isAndroid;
    if (!isAndroid) return null;

    try {
      final raw =
          await (debugExitInfoFetcher?.call() ??
              _exitInfoChannel.invokeMapMethod<Object?, Object?>(
                'getLatestExitInfo',
              ));
      if (raw == null) return null;

      final info = AndroidExitInfo.fromMap(raw);
      _latestExitInfo = info;

      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      final lastRecordedKey = prefs.getString(_prefsLastRecordedExitKey);
      if (lastRecordedKey != info.dedupeKey) {
        await prefs.setString(_prefsLastRecordedExitKey, info.dedupeKey);
        recordMinimalEvent(
          'exit_info',
          level: info.isAbnormal ? LogLevel.warn : LogLevel.info,
          failureStage: info.isAbnormal ? 'previous_process_exit' : null,
          exceptionType: info.reason,
          status: 'pid=${info.pid}',
          flushImmediately: info.isAbnormal,
        );
      }
      return info;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      recordMinimalEvent(
        'exit_info_unavailable',
        level: LogLevel.warn,
        failureStage: 'collect_exit_info',
        exceptionType: error.code,
      );
      return null;
    } catch (error) {
      recordMinimalEvent(
        'exit_info_error',
        level: LogLevel.warn,
        failureStage: 'collect_exit_info',
        exceptionType: error.runtimeType.toString(),
      );
      return null;
    }
  }

  Future<void> flushMinimalDiagnostics() => _minimal.flushMinimalDiagnostics();
  Future<String> readMinimalDiagnosticTrail() =>
      _minimal.readMinimalDiagnosticTrail();

  void auth(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    bool force = false,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
  }) {
    log(
      level,
      LogCategory.auth,
      message,
      error: error,
      stackTrace: stackTrace,
      force: force,
      triggerSource: triggerSource,
      domain: domain,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
    );
  }

  void network(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    bool force = false,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
  }) {
    log(
      level,
      LogCategory.network,
      message,
      error: error,
      stackTrace: stackTrace,
      force: force,
      triggerSource: triggerSource,
      domain: domain,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
    );
  }

  void webview(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    bool force = false,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
  }) {
    log(
      level,
      LogCategory.webview,
      message,
      error: error,
      stackTrace: stackTrace,
      force: force,
      triggerSource: triggerSource,
      domain: domain,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
    );
  }

  void ui(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    bool force = false,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
  }) {
    log(
      level,
      LogCategory.ui,
      message,
      error: error,
      stackTrace: stackTrace,
      force: force,
      triggerSource: triggerSource,
      domain: domain,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
    );
  }

  void storage(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    bool force = false,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
  }) {
    log(
      level,
      LogCategory.storage,
      message,
      error: error,
      stackTrace: stackTrace,
      force: force,
      triggerSource: triggerSource,
      domain: domain,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
    );
  }

  void bootstrap(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    bool force = false,
    String? triggerSource,
    String? domain,
    String? correlationId,
    int? networkGeneration,
    int? retryCount,
    String? failureStage,
    String? exceptionType,
  }) {
    log(
      level,
      LogCategory.bootstrap,
      message,
      error: error,
      stackTrace: stackTrace,
      force: force,
      triggerSource: triggerSource,
      domain: domain,
      correlationId: correlationId,
      networkGeneration: networkGeneration,
      retryCount: retryCount,
      failureStage: failureStage,
      exceptionType: exceptionType,
    );
  }

  bool _shouldLog(
    LogLevel level,
    LogCategory category,
    LogConfig activeConfig,
  ) {
    if (level == LogLevel.error) {
      return true;
    }
    if (level.index < activeConfig.minimumLevel.index) {
      return false;
    }
    return activeConfig.enabledCategories.contains(category);
  }

  LogLevel _parseLevel(String? name, {required LogLevel fallback}) {
    for (final level in LogLevel.values) {
      if (level.name == name) {
        return level;
      }
    }
    return fallback;
  }

  Set<LogCategory> _parseCategories(List<String>? names) {
    if (names == null || names.isEmpty) {
      return const LogConfig.defaults().enabledCategories;
    }

    final categories = <LogCategory>{};
    for (final name in names) {
      for (final category in LogCategory.values) {
        if (category.name == name) {
          categories.add(category);
        }
      }
    }
    return categories.isEmpty
        ? const LogConfig.defaults().enabledCategories
        : categories;
  }

  @visibleForTesting
  void debugReset() {
    _minimal._minimalFlushTimer?.cancel();
    _minimal = _MinimalDiagnosticStore();
    _daily = _DailyLogStore();
    _buffer.clear();
    _authTrail.clear();
    loggingEnabled.value = true;
    diagnosticCapture.value = false;
    config.value = const LogConfig.defaults();
    _prefs = null;
    _initialized = false;
    _launchGeneration = 0;
    _previousLaunchGeneration = null;
    _lastStartupStage = null;
    _previousStartupStage = null;
    _latestExitInfo = null;
    debugDirectoryProvider = null;
    debugExitInfoFetcher = null;
    debugIsAndroidOverride = null;
    TraceContext.debugReset();
  }
}
