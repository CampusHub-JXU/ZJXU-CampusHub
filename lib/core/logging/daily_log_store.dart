part of 'app_logger.dart';

final class _DailyLogStore {
  static const int _retentionDays = 3;
  Directory? _logDir;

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
}
