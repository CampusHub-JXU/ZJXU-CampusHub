import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/widgets/app_feedback.dart';
import 'shuati_legacy_backup.dart';

/// 点「刷题助手」时的一次性旧库数据恢复引导。
///
/// 仅在本地仍留有旧原生 `shuati.db` 数据、且用户未选择过「直接打开」或已成功导出时
/// 弹出确认框；无旧数据或插件不可用时直接放行（返回 `true`），调用方照常打开新版网页。
abstract final class ShuatiLegacyRecovery {
  static const String _handledKey = 'shuati_legacy_backup_handled';

  /// 返回 `true` 表示调用方继续打开新版刷题网页；`false` 表示本次流程已中止
  /// （例如用户取消了文件另存或导出失败，留在原页可再次尝试）。
  static Future<bool> confirmIfNeeded(
    BuildContext context, {
    Future<ShuatiLegacySummary?> Function()? inspect,
    Future<String> Function()? exportJson,
    Future<String?> Function(
      String fileName,
      String extension,
      Uint8List bytes,
    )?
    saveFile,
  }) async {
    try {
      final handled = await _isHandled().timeout(
        const Duration(milliseconds: 800),
        onTimeout: () => false,
      );
      if (handled) return true;
    } catch (_) {}

    ShuatiLegacySummary? summary;
    try {
      summary = await (inspect ?? () => inspectShuatiLegacyDb())().timeout(
        const Duration(seconds: 2),
      );
    } catch (_) {
      summary = null;
    }
    if (summary == null || !summary.hasData) return true;
    if (!context.mounted) return false;

    final choice = await showCampusDialog(
      context,
      title: '检测到旧版刷题数据',
      content:
          '本地还留有 ${summary.questionCount} 道题（${summary.bankCount} 个题库、'
          '${summary.recordCount} 条练习记录），可导出后在新版刷题的「设置 → 恢复备份」导入。',
      confirm: '导出备份',
      cancel: '直接打开',
      useRootNavigator: true,
    );
    if (!context.mounted) return false;

    if (choice != true) {
      // choice == false 是明确点了「直接打开」，不再提示；点遮罩/返回键关闭则下次仍提醒。
      if (choice == false) await _setHandled();
      return true;
    }

    try {
      final jsonText =
          await (exportJson ?? () => exportShuatiLegacyBackupJson())();
      final t = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp =
          '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}';
      final bytes = Uint8List.fromList(utf8.encode(jsonText));
      final saver = saveFile ?? _defaultSaveFile;
      final savedPath = await saver('刷题备份_$stamp.json', 'json', bytes);
      if (savedPath == null || savedPath.isEmpty) return false;

      await _setHandled();
      if (context.mounted) {
        AppFeedback.toast(context, '备份已保存，可在刷题页「设置 → 恢复备份」导入');
      }
      return true;
    } catch (_) {
      if (context.mounted) AppFeedback.toast(context, '导出旧刷题数据失败，请稍后重试');
      return false;
    }
  }

  static Future<String?> _defaultSaveFile(
    String fileName,
    String extension,
    Uint8List bytes,
  ) {
    return FilePicker.platform.saveFile(
      dialogTitle: '保存刷题数据备份',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: [extension],
      bytes: bytes,
    );
  }

  static Future<bool> _isHandled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_handledKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _setHandled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_handledKey, true);
    } catch (_) {}
  }
}
