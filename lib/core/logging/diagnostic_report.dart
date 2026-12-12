part of 'app_logger.dart';

extension _DiagnosticReport on AppLogger {
  /// 导出用的 Markdown 报告：内存报告 +（开启完整采集时）今天的持久化日志尾部。
  ///
  /// 持久化部分可能包含本次启动之前的记录，也可能与内存部分重复；它只在
  /// Release 开启 [diagnosticCapture] 或 Debug 构建中存在。读取失败不影响
  /// 内存报告。报告只在本机生成，不联网、不上传。
  Future<String> _buildDiagnosticReport({String appVersion = 'unknown'}) async {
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
      _writeLogBlock(buffer, traces, language: 'jsonl');
    }
    final minimalTrail = await readMinimalDiagnosticTrail();
    if (minimalTrail.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('## 持久化最小诊断轨迹（跨重启，本地上限 128KB）')
        ..writeln();
      _writeLogBlock(buffer, _scrub(minimalTrail));
    }
    if (!diagnosticCaptureActive) return buffer.toString();
    final tail = await _daily._readTodayPersistedLogTail();
    if (tail == null || tail.isEmpty) return buffer.toString();
    buffer
      ..writeln()
      ..writeln('## 持久化日志（今日最后 200 行）')
      ..writeln()
      ..writeln('> 可能与本文件上方的最近日志重复。');
    _writeLogBlock(buffer, _scrub(tail));
    return buffer.toString();
  }

  /// 完整诊断报告（Markdown）：环境元数据 + 认证轨迹 + 最近的非认证日志。
  ///
  /// 报告只读内存，不联网、不上传；所有条目已经过 [_scrub]。非认证部分在
  /// Release 默认只含强制错误，开启 [diagnosticCapture] 后包含网络 / 启动 /
  /// UI 等常规日志。标题层级供用户直接保存为 `.md` 阅读。
  String _formatDiagnosticReport({String appVersion = 'unknown'}) {
    final now = DateTime.now();
    final recentIssues = <LogEntry>[
      ..._authTrail.where((entry) => entry.level.index >= LogLevel.warn.index),
      ..._buffer.where(
        (entry) =>
            entry.category != LogCategory.auth &&
            entry.level.index >= LogLevel.warn.index,
      ),
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final recentIssueTail = recentIssues.length > 20
        ? recentIssues.sublist(recentIssues.length - 20)
        : recentIssues;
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
      ..writeln('## 排障摘要（最近告警/错误 ${recentIssueTail.length} 条）');
    _writeLogBlock(
      buffer,
      recentIssueTail.map(_formatDiagnosticEvent).join('\n'),
      language: 'jsonl',
    );
    buffer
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

  void _writeLogBlock(
    StringBuffer buffer,
    String content, {
    String language = '',
  }) {
    var fence = '```';
    while (content.contains(fence)) {
      fence = '$fence`';
    }
    buffer.writeln('$fence$language');
    if (content.isNotEmpty) {
      buffer.writeln(content);
    } else if (language.isEmpty) {
      buffer.writeln('（无）');
    }
    buffer.writeln(fence);
  }

  String _formatDiagnosticEvent(LogEntry entry) => jsonEncode({
    'ts': entry.timestamp.toUtc().toIso8601String(),
    'level': entry.level.name,
    'category': entry.category.name,
    'message': entry.message,
    if (entry.triggerSource != null) 'trigger': entry.triggerSource,
    if (entry.domain != null) 'domain': entry.domain,
    if (entry.correlationId != null) 'traceId': entry.correlationId,
    if (entry.networkGeneration != null) 'netGen': entry.networkGeneration,
    if (entry.retryCount != null) 'retry': entry.retryCount,
    if (entry.failureStage != null) 'failureStage': entry.failureStage,
    if (entry.exceptionType != null) 'exceptionType': entry.exceptionType,
  });
}
