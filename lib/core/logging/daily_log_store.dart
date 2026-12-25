part of 'app_logger.dart';

final class _DailyLogStore {
  static const int _retentionDays = 3;

  /// 待写盘的完整诊断日志行上限，避免异常刷屏耗尽内存。
  static const int _maxPendingLines = 2000;
  Directory? _logDir;
  final ListQueue<_DailyLogLine> _pending = ListQueue<_DailyLogLine>();
  Future<void>? _drainFuture;

  /// 按需准备按日日志目录（Debug 或 Release 开启完整诊断日志时）。
  Future<void> prepare(
    Future<Directory> Function()? debugDirectoryProvider,
  ) async {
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

  Future<String?> _readTodayPersistedLogTail({int maxLines = 200}) async {
    while (_drainFuture != null) {
      await _drainFuture;
    }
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

  /// 串行批量追加日志：同一时刻最多一个文件写入在途，写入期间新到的日志
  /// 合并进下一批，避免每个请求突发日志争抢同一个文件与 IO 线程。
  Future<void> _appendToFile(LogEntry entry) {
    if (_logDir == null) return Future<void>.value();
    if (_pending.length >= _maxPendingLines) {
      _pending.removeFirst();
    }
    _pending.addLast(
      _DailyLogLine(_logFileForDate(entry.timestamp), entry.formatted),
    );
    return _drainFuture ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_pending.isNotEmpty) {
        final batch = _pending.toList(growable: false);
        _pending.clear();
        final groups = <String, List<String>>{};
        for (final line in batch) {
          groups.putIfAbsent(line.file.path, () => []).add(line.text);
        }
        for (final group in groups.entries) {
          try {
            await File(group.key).writeAsString(
              '${group.value.join('\n')}\n',
              mode: FileMode.append,
            );
          } catch (_) {
            // Non-blocking - swallow file write failures.
          }
        }
      }
    } finally {
      _drainFuture = null;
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
}

final class _DailyLogLine {
  const _DailyLogLine(this.file, this.text);

  final File file;
  final String text;
}
