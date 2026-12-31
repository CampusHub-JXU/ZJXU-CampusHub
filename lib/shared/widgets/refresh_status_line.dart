import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

/// 数据卡底部的统一刷新状态行，实现收敛到 UI 库 [CampusRefreshStatus]：
/// 「更新于 HH:mm」纯文本 + 行尾紧凑刷新图标；正在刷新追加「 · 正在刷新」，
/// 获取/刷新失败追加失败原因。
class RefreshStatusLine extends StatelessWidget {
  const RefreshStatusLine({
    super.key,
    this.updatedAt,
    this.refreshing = false,
    this.failed = false,
    this.failureMessage,
    this.loadingLabel = '正在获取…',
    this.onRefresh,
    this.refreshTooltip = '刷新',
    this.color,
    this.prefix,
    this.now,
  });

  final DateTime? updatedAt;
  final bool refreshing;
  final bool failed;
  final String? failureMessage;
  final String loadingLabel;
  final VoidCallback? onRefresh;
  final String refreshTooltip;
  final Color? color;
  final String? prefix;
  final DateTime? now;

  static String formatUpdatedAt(DateTime time, [DateTime? now]) =>
      CampusRefreshStatus.formatUpdatedAt(time, now);

  @override
  Widget build(BuildContext context) => CampusRefreshStatus(
    updatedAt: updatedAt,
    refreshing: refreshing,
    failed: failed,
    failureMessage: failureMessage,
    loadingLabel: loadingLabel,
    onRefresh: onRefresh,
    refreshTooltip: refreshTooltip,
    color: color,
    prefix: prefix,
    now: now,
  );
}
