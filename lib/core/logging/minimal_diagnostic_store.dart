part of 'app_logger.dart';

final class _MinimalDiagnosticStore {
  int _launchGeneration = 0;
  static const minimalDiagMaxFileBytes = AppLogger.minimalDiagMaxFileBytes;
  static const maxPendingMinimalLines = AppLogger.maxPendingMinimalLines;
  static const int _minimalLineMaxChars = 1024;
  static const Duration _minimalBatchInterval = Duration(milliseconds: 200);
  static const String _minimalCurrentFileName = 'minimal_diag.log';
  static const String _minimalPreviousFileName = 'minimal_diag.prev.log';
  Directory? _minimalLogDir;
  bool get minimalDiagnosticsReady => _minimalLogDir != null;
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

  /// 准备最小持久化诊断目录（Release 关闭完整采集时也始终启用）。
  Future<void> prepare(
    int generation,
    Future<Directory> Function()? debugDirectoryProvider,
  ) async {
    _launchGeneration = generation;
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

  /// 记录结构化最小诊断事件（只含允许字段、异步批量写盘、轮转上限
  /// 2x64KB）。待落盘队列有界（[maxPendingMinimalLines]）：溢出丢弃最旧行，
  /// 连续重复的 error 事件合并为一条；两者都计入 [_droppedMinimalEvents]，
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
        ? _scrub(
            '$event|${stage ?? ''}|${domain ?? ''}|'
            '${failureStage ?? ''}|${exceptionType ?? ''}',
          )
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
}

/// 待落盘的一条最小轨迹行。[coalesceKey] 用于识别连续重复的 error 事件；
/// 空字符串表示不参与合并。
class _PendingMinimalLine {
  const _PendingMinimalLine(this.line, this.coalesceKey);

  final String line;
  final String coalesceKey;
}
