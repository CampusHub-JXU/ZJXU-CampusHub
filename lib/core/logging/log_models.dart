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
    this.triggerSource,
    this.domain,
    this.correlationId,
    this.networkGeneration,
    this.retryCount,
    this.failureStage,
    this.exceptionType,
  });

  final DateTime timestamp;
  final LogLevel level;
  final LogCategory category;
  final String message;
  final String? error;
  final String? stackTrace;
  final String? triggerSource;
  final String? domain;
  final String? correlationId;
  final int? networkGeneration;
  final int? retryCount;
  final String? failureStage;
  final String? exceptionType;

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
