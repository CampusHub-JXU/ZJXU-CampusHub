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

enum LogLevel { debug, info, warn, error }

enum LogCategory { auth, network, webview, ui, storage, bootstrap, general }

class LogConfig {
  const LogConfig({
    required this.minimumLevel,
    required this.enabledCategories,
    required this.webviewConsoleEnabled,
    required this.webviewLifecycleEnabled,
    required this.networkVerboseEnabled,
  });

  const LogConfig.defaults()
    : minimumLevel = LogLevel.info,
      enabledCategories = const {
        LogCategory.auth,
        LogCategory.network,
        LogCategory.webview,
        LogCategory.ui,
        LogCategory.storage,
        LogCategory.bootstrap,
        LogCategory.general,
      },
      webviewConsoleEnabled = false,
      webviewLifecycleEnabled = false,
      networkVerboseEnabled = false;

  final LogLevel minimumLevel;
  final Set<LogCategory> enabledCategories;
  final bool webviewConsoleEnabled;
  final bool webviewLifecycleEnabled;
  final bool networkVerboseEnabled;

  LogConfig copyWith({
    LogLevel? minimumLevel,
    Set<LogCategory>? enabledCategories,
    bool? webviewConsoleEnabled,
    bool? webviewLifecycleEnabled,
    bool? networkVerboseEnabled,
  }) {
    return LogConfig(
      minimumLevel: minimumLevel ?? this.minimumLevel,
      enabledCategories: enabledCategories ?? this.enabledCategories,
      webviewConsoleEnabled:
          webviewConsoleEnabled ?? this.webviewConsoleEnabled,
      webviewLifecycleEnabled:
          webviewLifecycleEnabled ?? this.webviewLifecycleEnabled,
      networkVerboseEnabled:
          networkVerboseEnabled ?? this.networkVerboseEnabled,
    );
  }
}

class LogEntry {
  static const String logPrefix = '[JXU]';

  LogEntry({
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
    this.error,
    this.stackTrace,
  });

  final DateTime timestamp;
  final LogLevel level;
  final LogCategory category;
  final String message;
  final String? error;
  final String? stackTrace;

  String get formatted {
    final ts = timestamp.toIso8601String();
    final tag = level.name.toUpperCase();
    final categoryTag = category.name;
    final errorSuffix = error == null || error!.isEmpty
        ? ''
        : ' | error=$error';
    final stackSuffix = stackTrace == null || stackTrace!.isEmpty
        ? ''
        : '\n$stackTrace';
    return '$logPrefix [$ts] [$tag] [$categoryTag] $message$errorSuffix$stackSuffix';
  }

  @override
  String toString() => formatted;
}

/// Android 11+ (API 30+) 上次进程退出诊断信息（来自 `ApplicationExitInfo`）。
class AndroidExitInfo {
  const AndroidExitInfo({
    required this.reasonCode,
    required this.reason,
    required this.status,
    required this.importanceCode,
    required this.importance,
    required this.processName,
    required this.pid,
    required this.timestampMs,
    this.description,
    this.pssKb = 0,
    this.rssKb = 0,
  });

  factory AndroidExitInfo.fromMap(Map<Object?, Object?> map) {
    return AndroidExitInfo(
      reasonCode: (map['reasonCode'] as num?)?.toInt() ?? 0,
      reason: map['reason']?.toString() ?? 'UNKNOWN',
      status: (map['status'] as num?)?.toInt() ?? 0,
      importanceCode: (map['importanceCode'] as num?)?.toInt() ?? 0,
      importance: map['importance']?.toString() ?? 'UNKNOWN',
      description: map['description']?.toString(),
      processName: map['processName']?.toString() ?? '',
      pid: (map['pid'] as num?)?.toInt() ?? 0,
      timestampMs: (map['timestampMs'] as num?)?.toInt() ?? 0,
      pssKb: (map['pssKb'] as num?)?.toInt() ?? 0,
      rssKb: (map['rssKb'] as num?)?.toInt() ?? 0,
    );
  }

  final int reasonCode;
  final String reason;
  final int status;
  final int importanceCode;
  final String importance;
  final String? description;
  final String processName;
  final int pid;
  final int timestampMs;
  final int pssKb;
  final int rssKb;

  static const Set<String> _abnormalReasons = {
    'CRASH',
    'CRASH_NATIVE',
    'ANR',
    'LOW_MEMORY',
    'SIGNALED',
    'INITIALIZATION_FAILURE',
    'EXCESSIVE_RESOURCE_USAGE',
  };

  bool get isAbnormal => _abnormalReasons.contains(reason);

  String get dedupeKey => '$pid:$timestampMs:$reasonCode';

  String get summary {
    final ts = timestampMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(timestampMs).toIso8601String()
        : 'unknown';
    final descPart = (description == null || description!.trim().isEmpty)
        ? ''
        : ' desc=${description!.trim()}';
    return 'reason=$reason($reasonCode) status=$status '
        'importance=$importance($importanceCode) pid=$pid '
        'proc=$processName pssKb=$pssKb rssKb=$rssKb ts=$ts$descPart';
  }
}

class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  static const int _bufferCapacity = 500;
  static const int _retentionDays = 3;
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
  static const int _minimalLineMaxChars = 1024;

  /// 待落盘最小轨迹行上限；超出后丢弃最旧行并计入 [droppedMinimalEvents]。
  static const int maxPendingMinimalLines = 300;

  /// 单条 error / stackTrace 文本进入脱敏前的长度上限，避免巨大输入
  /// 拖慢日志路径。
  static const int _maxErrorTextChars = 4 * 1024;
  static const int _maxStackTraceChars = 8 * 1024;
  static const Duration _minimalBatchInterval = Duration(milliseconds: 200);
  static const String _minimalCurrentFileName = 'minimal_diag.log';
  static const String _minimalPreviousFileName = 'minimal_diag.prev.log';
  static const MethodChannel _exitInfoChannel = MethodChannel(
    'edu.zjxu.jxucampushub/app_exit_info',
  );

  static final RegExp _studentIdPattern = RegExp(r'\d{10,12}');
  static final RegExp _paymentCodeDigitsPattern = RegExp(
    r'(?<!\d)\d{16,24}(?!\d)',
  );
  static final RegExp _mmPattern = RegExp(r'mm=[^\s&;]+');
  static final RegExp _passwordPattern = RegExp(r'password=[^\s&;]+');
  static final RegExp _sessionIdPattern = RegExp(
    r'JSESSIONID=[^\s;?&#]+',
    caseSensitive: false,
  );
  static final RegExp _ticketPattern = RegExp(r'ticket=[^\s&;]+');
  static final RegExp _tokenIdPattern = RegExp(
    r'tokenId=[^\s&;]+',
    caseSensitive: false,
  );
  static final RegExp _usernamePattern = RegExp(r'username=[^\s&;]+');
  static final RegExp _sysDatePattern = RegExp(r'sysDate=[^\s&;]+');
  static final RegExp _verifyPattern = RegExp(r'verify=[^\s&;]+');
  // Authorization 的凭证体整体遮蔽到行尾/管道符：Basic、Digest 等 scheme
  // 的值含空格与 base64 正文，只匹配单个非空白 token 会泄漏 scheme 之后的
  // 凭证。
  static final RegExp _cookieHeaderPattern = RegExp(
    r'\b((?:set-)?cookie)\s*:\s*[^\r\n|]+|\b(authorization)\s*:\s*(?:Bearer\s+|Basic\s+|Digest\s+)?[^\r\n|]+',
    caseSensitive: false,
  );
  static final RegExp _bearerPattern = RegExp(
    r'\bBearer\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _extraSecretKvPattern = RegExp(
    r'\b(passwd|secret|tgc|castgc|mod_auth_cas|wengine_vpn_ticket[^\s=;,&]*|session|access_token|refresh_token|pay(?:ment)?[_-]?code|qr[_-]?code|bar[_-]?code|auth[_-]?code|cookie|set-cookie)\s*=\s*[^\s&;,"\}\]|]+',
    caseSensitive: false,
  );
  static final RegExp _jsonSecretPattern = RegExp(
    r'"(password|passwd|mm|ticket|tgc|castgc|cookie|set-cookie|token|tokenId|access_token|refresh_token|pay(?:ment)?[_-]?code|qr[_-]?code|bar[_-]?code|auth[_-]?code|secret)"\s*:\s*"[^"]*"',
    caseSensitive: false,
  );
  static final RegExp _casTicketValuePattern = RegExp(
    r'\b(?:ST|TGT|TGC)-[A-Za-z0-9._-]+\b',
  );
  static final RegExp _queryParameterPattern = RegExp(
    r'([?&][^=\s&#]+)=([^&#\s]*)',
  );
  static final RegExp _phonePattern = RegExp(r'1[3-9]\d{9}');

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

  Directory? _logDir;
  Directory? _minimalLogDir;
  bool get minimalDiagnosticsReady => _minimalLogDir != null;
  SharedPreferences? _prefs;
  bool _initialized = false;

  int _launchGeneration = 0;
  int? _previousLaunchGeneration;
  String? _lastStartupStage;
  String? _previousStartupStage;
  AndroidExitInfo? _latestExitInfo;

  final ListQueue<_PendingMinimalLine> _pendingMinimalLines =
      ListQueue<_PendingMinimalLine>();
  Timer? _minimalFlushTimer;

  /// 同一时刻只允许一个排空循环在跑；排空期间新入队的事件由同一循环
  /// 拾取，避免 `Future.then` 闭包链无界累积。
  bool _minimalDrainActive = false;
  Future<void>? _minimalDrainFuture;

  /// 因队列溢出或连续重复错误合并而丢弃的最小轨迹事件累计计数。
  int _droppedMinimalEvents = 0;

  /// 已写入丢弃标记行的累计计数（用于计算标记中的增量）。
  int _markedDroppedEvents = 0;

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
  int get droppedMinimalEvents => _droppedMinimalEvents;

  /// 当前待落盘的最小轨迹行数（上限 [maxPendingMinimalLines]）。
  @visibleForTesting
  int get pendingMinimalLineCount => _pendingMinimalLines.length;

  Future<void> init() async {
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

    _previousLaunchGeneration = prefs.getInt(_prefsLaunchGenerationKey);
    _previousStartupStage = prefs.getString(_prefsLastStartupStageKey);
    _launchGeneration = (_previousLaunchGeneration ?? 0) + 1;
    _lastStartupStage = 'logger_init';
    await prefs.setInt(_prefsLaunchGenerationKey, _launchGeneration);
    await prefs.setString(_prefsLastStartupStageKey, _lastStartupStage!);

    await _prepareMinimalLogDir();
    if (diagnosticCaptureActive) {
      await _prepareLogDir();
    }

    final buildMode = kReleaseMode
        ? 'release'
        : kProfileMode
        ? 'profile'
        : 'debug';
    recordMinimalEvent(
      'launch_start',
      stage: _lastStartupStage,
      status: 'build=$buildMode',
    );
    // 不阻塞首帧关键路径等文件落盘：launch_start 已入有界队列，
    // 批量定时器与后续 flush 会持久化；上次代际/阶段信息在
    // SharedPreferences 与诊断报告的环境区中仍可见。
    unawaited(flushMinimalDiagnostics());
  }

  /// 按需准备按日日志目录（Debug 或 Release 开启完整诊断日志时）。
  Future<void> _prepareLogDir() async {
    if (_logDir != null) return;
    try {
      final appDir =
          await (debugDirectoryProvider?.call() ??
              getApplicationDocumentsDirectory());
      _logDir = Directory('${appDir.path}/logs');
      if (!_logDir!.existsSync()) {
        _logDir!.createSync(recursive: true);
      }
      await _cleanupOldLogs();
    } catch (_) {
      // File system unavailable (e.g. tests) - silently degrade.
    }
  }

  /// 准备最小持久化诊断目录（Release 关闭完整采集时也始终启用）。
  Future<void> _prepareMinimalLogDir() async {
    if (_minimalLogDir != null) return;
    try {
      final appDir =
          await (debugDirectoryProvider?.call() ??
              getApplicationDocumentsDirectory());
      final dir = Directory('${appDir.path}/logs');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _minimalLogDir = dir;
    } catch (_) {
      // File system unavailable (e.g. tests) - silently degrade.
    }
  }

  /// 开启/关闭 Release 完整诊断日志。Debug 构建始终记录，此开关无害。
  Future<void> setDiagnosticCapture(bool value) async {
    if (diagnosticCapture.value == value) return;
    diagnosticCapture.value = value;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setBool(_prefsDiagnosticCaptureKey, value);
    if (value) {
      await _prepareLogDir();
      log(LogLevel.info, LogCategory.bootstrap, '完整诊断日志采集已开启', force: true);
    } else {
      log(LogLevel.info, LogCategory.bootstrap, '完整诊断日志采集已关闭', force: true);
      if (!kDebugMode) _logDir = null;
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

  /// 导出用的 Markdown 报告：内存报告 +（开启完整采集时）今天的持久化日志尾部。
  ///
  /// 持久化部分可能包含本次启动之前的记录，也可能与内存部分重复；它只在
  /// Release 开启 [diagnosticCapture] 或 Debug 构建中存在。读取失败不影响
  /// 内存报告。报告只在本机生成，不联网、不上传。
  Future<String> buildDiagnosticReport({String appVersion = 'unknown'}) async {
    final report = formatDiagnosticReport(appVersion: appVersion);
    final buffer = StringBuffer(report);
    final diagnosticFailures = CampusDiagnosticFailure.formatRecent();
    if (diagnosticFailures.isNotEmpty) {
      buffer
        ..writeln('## 校园直连诊断异常')
        ..writeln(diagnosticFailures)
        ..writeln();
    }
    final traces = TraceContext.formatRecent();
    if (traces.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('## 校园直连传输轨迹')
        ..writeln(
          '> 通道耗时从 Dart 发送到收到回复。原生耗时从 OkHttp 入队到收到响应头，含排队。两者均不含业务或认证等待。',
        );
      _writeLogBlock(buffer, traces);
    }
    final minimalTrail = await readMinimalDiagnosticTrail();
    if (minimalTrail.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('## 持久化最小诊断轨迹（跨重启，本地上限 128KB）')
        ..writeln();
      _writeLogBlock(buffer, minimalTrail);
    }
    if (!diagnosticCaptureActive) return buffer.toString();
    final tail = await _readTodayPersistedLogTail();
    if (tail == null || tail.isEmpty) return buffer.toString();
    buffer
      ..writeln()
      ..writeln('## 持久化日志（今日最后 200 行）')
      ..writeln()
      ..writeln('> 可能与本文件上方的最近日志重复。');
    _writeLogBlock(buffer, tail);
    return buffer.toString();
  }

  Future<String?> _readTodayPersistedLogTail({int maxLines = 200}) async {
    final dir = _logDir;
    if (dir == null) return null;
    try {
      final file = _logFileForDate(DateTime.now());
      if (!await file.exists()) return null;
      final lines = await file.readAsLines();
      if (lines.isEmpty) return null;
      return lines
          .skip(lines.length > maxLines ? lines.length - maxLines : 0)
          .join('\n');
    } catch (_) {
      return null;
    }
  }

  /// 完整诊断报告（Markdown）：环境元数据 + 认证轨迹 + 最近的非认证日志。
  ///
  /// 报告只读内存，不联网、不上传；所有条目已经过 [_scrub]。非认证部分在
  /// Release 默认只含强制错误，开启 [diagnosticCapture] 后包含网络 / 启动 /
  /// UI 等常规日志。标题层级供用户直接保存为 `.md` 阅读。
  String formatDiagnosticReport({String appVersion = 'unknown'}) {
    final now = DateTime.now();
    final nonAuth = _buffer
        .where((entry) => entry.category != LogCategory.auth)
        .toList(growable: false);
    final buffer = StringBuffer()
      ..writeln('# JXU 完整诊断日志')
      ..writeln()
      ..writeln(
        '> 本文件由 App 在本机生成，不会自动上传。日志已按 AppLogger 规则脱敏；'
        '如含课程名、URL 等业务文本，分享前请自行确认。',
      )
      ..writeln()
      ..writeln('## 环境')
      ..writeln()
      ..writeln('- 生成时间：`${now.toIso8601String()}`')
      ..writeln('- 时区：${now.timeZoneName}（${now.timeZoneOffset.inMinutes} 分钟）')
      ..writeln('- 应用：$appVersion')
      ..writeln(
        '- 平台：${Platform.operatingSystem} '
        '${_singleLine(Platform.operatingSystemVersion)}',
      )
      ..writeln('- Dart：${_singleLine(Platform.version)}')
      ..writeln(
        '- 构建：${kReleaseMode
            ? 'release'
            : kProfileMode
            ? 'profile'
            : 'debug'}',
      )
      ..writeln(
        '- 完整采集：${diagnosticCapture.value}'
        '（active=$diagnosticCaptureActive）',
      )
      ..writeln('- 日志开关：${loggingEnabled.value}')
      ..writeln('- 最低级别：${config.value.minimumLevel.name}')
      ..writeln(
        '- 分类：${config.value.enabledCategories.map((c) => c.name).join(', ')}',
      )
      ..writeln(
        '- WebView：lifecycle=${config.value.webviewLifecycleEnabled}, '
        'console=${config.value.webviewConsoleEnabled}',
      )
      ..writeln('- 网络详细日志：${config.value.networkVerboseEnabled}')
      ..writeln(
        '- 启动代际：gen=$_launchGeneration'
        '（上次=${_previousLaunchGeneration ?? 0}, '
        '上次阶段=${_previousStartupStage ?? 'none'}, '
        '当前阶段=${_lastStartupStage ?? 'none'}）',
      )
      ..writeln(
        '- 上次进程退出：${_latestExitInfo == null ? '未记录/不支持' : _scrub(_latestExitInfo!.summary)}',
      )
      ..writeln('- 条数：认证 ${_authTrail.length} 条 / 其他 ${nonAuth.length} 条')
      ..writeln()
      ..writeln('## 认证轨迹（${_authTrail.length} 条）');
    _writeLogBlock(
      buffer,
      _authTrail.map((entry) => entry.formatted).join('\n'),
    );
    buffer
      ..writeln()
      ..writeln('## 最近日志（非认证，${nonAuth.length} 条）');
    _writeLogBlock(buffer, nonAuth.map((entry) => entry.formatted).join('\n'));
    return buffer.toString();
  }

  static String _singleLine(String value) =>
      value.replaceAll('\r', ' ').replaceAll('\n', ' ');

  /// 用围栏包住原始日志；围栏长度会避开内容里已有的反引号串。
  void _writeLogBlock(StringBuffer buffer, String content) {
    var fence = '```';
    while (content.contains(fence)) {
      fence = '$fence`';
    }
    buffer
      ..writeln(fence)
      ..writeln(content.isEmpty ? '（无）' : content)
      ..writeln(fence);
  }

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
    if (isAuthTrailEntry) {
      _recordAuthTrail(level, message, error);
    }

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
    if (!diagnosticCaptureActive && !force) return;
    if (!loggingEnabled.value && !force) return;

    final activeConfig = config.value;
    if (!_shouldLog(level, category, activeConfig, force: force)) {
      return;
    }

    final entry = LogEntry(
      timestamp: DateTime.now(),
      level: level,
      category: category,
      message: _scrub(message),
      // 先限长再脱敏：深层嵌套堆栈或超大异常消息不拖慢日志路径。
      error: error == null
          ? null
          : _scrub(_boundedText('$error', _maxErrorTextChars)),
      stackTrace: stackTrace == null
          ? null
          : _scrub(_boundedText('$stackTrace', _maxStackTraceChars)),
    );

    if (_buffer.length >= _bufferCapacity) {
      _buffer.removeFirst();
    }
    _buffer.addLast(entry);

    debugPrint(entry.formatted);
    _appendToFile(entry);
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
    final line = _formatMinimalLine(
      timestamp: DateTime.now(),
      level: level,
      event: event,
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
    );
    // 仅 error 级事件按结构化签名合并连续重复项；其它事件原样入队。
    final coalesceKey = level == LogLevel.error
        ? '$event|${stage ?? ''}|${domain ?? ''}|'
              '${failureStage ?? ''}|${exceptionType ?? ''}'
        : '';
    if (coalesceKey.isNotEmpty &&
        _pendingMinimalLines.isNotEmpty &&
        _pendingMinimalLines.last.coalesceKey == coalesceKey) {
      _droppedMinimalEvents++;
    } else {
      if (_pendingMinimalLines.length >= maxPendingMinimalLines) {
        _pendingMinimalLines.removeFirst();
        _droppedMinimalEvents++;
      }
      _pendingMinimalLines.addLast(_PendingMinimalLine(line, coalesceKey));
    }

    if (_minimalLogDir == null) {
      return;
    }
    if (flushImmediately) {
      unawaited(flushMinimalDiagnostics());
    } else {
      _minimalFlushTimer ??= Timer(_minimalBatchInterval, () {
        _minimalFlushTimer = null;
        unawaited(flushMinimalDiagnostics());
      });
    }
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

  /// 将挂起的最小诊断缓冲异步刷盘（用于关键错误或退到后台时）。
  ///
  /// 同一时刻只有一个排空循环：已有循环在跑时直接返回同一 future，
  /// 不再叠加 `Future.then` 闭包链。
  Future<void> flushMinimalDiagnostics() {
    _minimalFlushTimer?.cancel();
    _minimalFlushTimer = null;
    if (_minimalDrainActive) return _minimalDrainFuture!;
    _minimalDrainActive = true;
    _minimalDrainFuture = _drainMinimalQueue();
    return _minimalDrainFuture!;
  }

  Future<void> _drainMinimalQueue() async {
    try {
      final dir = _minimalLogDir;
      if (dir == null) return;
      while (_pendingMinimalLines.isNotEmpty) {
        final batch = <String>[];
        while (_pendingMinimalLines.isNotEmpty) {
          batch.add(_pendingMinimalLines.removeFirst().line);
        }
        final droppedSinceMark = _droppedMinimalEvents - _markedDroppedEvents;
        if (droppedSinceMark > 0) {
          batch.add(
            '[${DateTime.now().toIso8601String()}] [WARN] '
            'gen=$_launchGeneration event=minimal_events_dropped '
            'count=$droppedSinceMark total=$_droppedMinimalEvents',
          );
          _markedDroppedEvents = _droppedMinimalEvents;
        }
        await _writeMinimalBatchToDir(dir, batch);
      }
    } finally {
      _minimalDrainActive = false;
      _minimalDrainFuture = null;
    }
  }

  /// 读取本地轮转的最小诊断轨迹（按时间先后合并 prev + current）。
  Future<String> readMinimalDiagnosticTrail() async {
    await flushMinimalDiagnostics();
    final dir = _minimalLogDir;
    if (dir == null) return '';

    try {
      final parts = <String>[];
      final prevFile = File('${dir.path}/$_minimalPreviousFileName');
      if (await prevFile.exists()) {
        final prevText = (await prevFile.readAsString()).trimRight();
        if (prevText.isNotEmpty) parts.add(prevText);
      }
      final currentFile = File('${dir.path}/$_minimalCurrentFileName');
      if (await currentFile.exists()) {
        final currentText = (await currentFile.readAsString()).trimRight();
        if (currentText.isNotEmpty) parts.add(currentText);
      }
      return parts.join('\n');
    } catch (_) {
      return '';
    }
  }

  void _recordAuthTrail(LogLevel level, String message, Object? error) {
    if (_authTrail.length >= authTrailCapacity) {
      _authTrail.removeFirst();
    }
    _authTrail.addLast(
      LogEntry(
        timestamp: DateTime.now(),
        level: level,
        category: LogCategory.auth,
        message: _scrub(message),
        error: error == null
            ? null
            : _scrub(_boundedText('$error', _maxErrorTextChars)),
      ),
    );
  }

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
    LogConfig activeConfig, {
    required bool force,
  }) {
    if (force || level == LogLevel.error) {
      return true;
    }
    if (level.index < activeConfig.minimumLevel.index) {
      return false;
    }
    return activeConfig.enabledCategories.contains(category);
  }

  /// 限长截断，避免对超大 error / stackTrace 文本做昂贵的正则脱敏。
  static String _boundedText(String value, int maxChars) =>
      value.length <= maxChars
      ? value
      : '${value.substring(0, maxChars)}...(truncated)';

  String _scrub(String input) {
    var result = input;
    result = result.replaceAll(_sessionIdPattern, 'JSESSIONID=[REDACTED]');
    result = result.replaceAll(_ticketPattern, 'ticket=[REDACTED]');
    result = result.replaceAll(_tokenIdPattern, 'tokenId=[REDACTED]');
    result = result.replaceAll(_usernamePattern, 'username=[REDACTED]');
    result = result.replaceAll(_sysDatePattern, 'sysDate=[REDACTED]');
    result = result.replaceAll(_verifyPattern, 'verify=[REDACTED]');
    result = result.replaceAll(_passwordPattern, 'password=[REDACTED]');
    result = result.replaceAll(_mmPattern, 'mm=[REDACTED]');
    result = result.replaceAllMapped(
      _cookieHeaderPattern,
      (match) => '${match.group(1) ?? match.group(2)}: [REDACTED]',
    );
    result = result.replaceAll(_bearerPattern, 'Bearer [REDACTED]');
    result = result.replaceAllMapped(
      _extraSecretKvPattern,
      (match) => '${match.group(1)}=[REDACTED]',
    );
    result = result.replaceAllMapped(
      _jsonSecretPattern,
      (match) => '"${match.group(1)}":"[REDACTED]"',
    );
    result = result.replaceAll(_casTicketValuePattern, '[REDACTED]');
    result = result.replaceAll(_paymentCodeDigitsPattern, '[REDACTED]');
    result = result.replaceAll(_phonePattern, '[REDACTED]');
    result = result.replaceAll(_studentIdPattern, '[REDACTED]');
    // Vendor-specific query keys can carry one-time CAS/WebVPN credentials.
    // Preserve keys for diagnosis, but never export query values.
    result = result.replaceAllMapped(
      _queryParameterPattern,
      (match) => '${match.group(1)}=[REDACTED]',
    );
    return result;
  }

  String _formatMinimalLine({
    required DateTime timestamp,
    required LogLevel level,
    required String event,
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
  }) {
    final parts = <String>[
      '[${timestamp.toIso8601String()}]',
      '[${level.name.toUpperCase()}]',
      'gen=$_launchGeneration',
      'event=${_cleanField(event)}',
    ];
    if (stage != null && stage.isNotEmpty) {
      parts.add('stage=${_cleanField(stage)}');
    }
    if (domain != null && domain.isNotEmpty) {
      parts.add('domain=${_cleanField(domain)}');
    }
    if (triggerSource != null && triggerSource.isNotEmpty) {
      parts.add('trigger=${_cleanField(triggerSource)}');
    }
    if (correlationId != null && correlationId.isNotEmpty) {
      parts.add('cid=${_cleanField(correlationId)}');
    }
    if (networkGeneration != null) {
      parts.add('netGen=$networkGeneration');
    }
    if (retryCount != null) {
      parts.add('retry=$retryCount');
    }
    if (failureStage != null && failureStage.isNotEmpty) {
      parts.add('failStage=${_cleanField(failureStage)}');
    }
    if (exceptionType != null && exceptionType.isNotEmpty) {
      parts.add('errType=${_cleanField(exceptionType)}');
    }
    if (status != null && status.isNotEmpty) {
      parts.add('status=${_cleanField(status)}');
    }
    if (revision != null) {
      parts.add('revision=$revision');
    }
    final line = parts.join(' ');
    // 允许字段之外不落盘任何任意文本：detail / message / error.toString()
    // / headers / 堆栈均被排除在 always-on 最小轨迹之外。
    if (line.length <= _minimalLineMaxChars) return line;
    return '${line.substring(0, _minimalLineMaxChars - 3)}...';
  }

  String _cleanField(String value) =>
      _scrub(_singleLine(value)).trim().replaceAll(RegExp(r'\s+'), '_');

  Future<void> _writeMinimalBatchToDir(
    Directory dir,
    List<String> lines,
  ) async {
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      var currentFile = File('${dir.path}/$_minimalCurrentFileName');
      final prevFile = File('${dir.path}/$_minimalPreviousFileName');
      var currentLength = await currentFile.exists()
          ? await currentFile.length()
          : 0;

      final chunkBuilder = BytesBuilder(copy: false);
      for (final line in lines) {
        final encoded = utf8.encode('$line\n');
        if (currentLength + chunkBuilder.length + encoded.length >
            minimalDiagMaxFileBytes) {
          if (chunkBuilder.isNotEmpty) {
            await currentFile.writeAsBytes(
              chunkBuilder.takeBytes(),
              mode: FileMode.append,
              flush: true,
            );
          }
          if (await currentFile.exists()) {
            if (await prevFile.exists()) {
              await prevFile.delete();
            }
            await currentFile.rename(prevFile.path);
          }
          currentFile = File('${dir.path}/$_minimalCurrentFileName');
          currentLength = 0;
        }
        chunkBuilder.add(encoded);
      }
      if (chunkBuilder.isNotEmpty) {
        await currentFile.writeAsBytes(
          chunkBuilder.takeBytes(),
          mode: FileMode.append,
          flush: true,
        );
      }
    } catch (_) {
      // Non-blocking - swallow file write failures.
    }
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

  Future<void> _appendToFile(LogEntry entry) async {
    final dir = _logDir;
    if (dir == null) return;

    try {
      final file = _logFileForDate(entry.timestamp);
      await file.writeAsString(
        '${entry.formatted}\n',
        mode: FileMode.append,
        flush: false,
      );
    } catch (_) {
      // Non-blocking - swallow file write failures.
    }
  }

  File _logFileForDate(DateTime date) {
    final stamp =
        '${date.year}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}';
    return File('${_logDir!.path}/app_$stamp.log');
  }

  Future<void> _cleanupOldLogs() async {
    final dir = _logDir;
    if (dir == null) return;

    final cutoff = DateTime.now().subtract(
      const Duration(days: _retentionDays),
    );

    try {
      final files = dir.listSync().whereType<File>();
      for (final file in files) {
        final name = file.uri.pathSegments.last;
        final match = RegExp(r'app_(\d{8})\.log').firstMatch(name);
        if (match == null) continue;

        final dateStr = match.group(1)!;
        final year = int.tryParse(dateStr.substring(0, 4));
        final month = int.tryParse(dateStr.substring(4, 6));
        final day = int.tryParse(dateStr.substring(6, 8));
        if (year == null || month == null || day == null) continue;

        final fileDate = DateTime(year, month, day);
        if (fileDate.isBefore(cutoff)) {
          await file.delete();
        }
      }
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  @visibleForTesting
  void debugReset() {
    _minimalFlushTimer?.cancel();
    _minimalFlushTimer = null;
    _pendingMinimalLines.clear();
    _minimalDrainActive = false;
    _minimalDrainFuture = null;
    _droppedMinimalEvents = 0;
    _markedDroppedEvents = 0;
    _buffer.clear();
    _authTrail.clear();
    loggingEnabled.value = true;
    diagnosticCapture.value = false;
    config.value = const LogConfig.defaults();
    _logDir = null;
    _minimalLogDir = null;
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
  }
}

/// 待落盘的一条最小轨迹行。[coalesceKey] 用于识别连续重复的 error 事件；
/// 空字符串表示不参与合并。
class _PendingMinimalLine {
  const _PendingMinimalLine(this.line, this.coalesceKey);

  final String line;
  final String coalesceKey;
}
