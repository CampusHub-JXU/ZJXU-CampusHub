import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app_feedback.dart';

/// 复制文本到剪贴板并弹轻提示。
/// PlatformException（部分 ROM 限制剪贴板）降级为「复制失败」提示。
/// [doneLabel] 覆盖成功文案（如「关键词已复制」），默认「链接已复制」。
Future<void> copyTextWithFeedback(
  BuildContext context,
  String text, {
  String doneLabel = '链接已复制',
}) async {
  var copied = false;
  try {
    await Clipboard.setData(ClipboardData(text: text));
    copied = true;
  } on PlatformException {
    copied = false;
  }
  if (context.mounted) AppFeedback.toast(context, copied ? doneLabel : '复制失败');
}
