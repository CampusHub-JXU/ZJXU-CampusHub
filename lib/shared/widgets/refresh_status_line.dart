import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';

/// 数据卡底部的一行刷新状态：「HH:mm 更新 · 正在刷新」。
///
/// 统一替代各页的通栏「刷新xx / 正在刷新」按钮（见 design-guidelines 4.5）：
/// 刷新中显示 12px 小 spinner；失败时改为「· 刷新失败」并转 error 色，
/// 时间始终是上次成功的时间，不以缓存冒充本次刷新成功。
///
/// [onRefresh] 非空时在行尾放一个 48×48 的刷新按钮（刷新中禁用）。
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

  /// 上次成功更新的时间；为空表示还没有任何数据。
  final DateTime? updatedAt;
  final bool refreshing;
  final bool failed;

  /// 已知失败原因；为空时保留通用失败文案。
  final String? failureMessage;

  /// 没有 [updatedAt] 且正在刷新时的文案（首次加载）。
  final String loadingLabel;
  final VoidCallback? onRefresh;
  final String refreshTooltip;

  /// 覆盖文字 / spinner 颜色（放在 primaryContainer 等彩色卡上时用）。
  final Color? color;

  /// 拼在时间文案之前的读数补充（如「47% · 满电 100 度」），以「 · 」相连。
  final String? prefix;

  /// 测试注入的当前时间。
  final DateTime? now;

  static String formatUpdatedAt(DateTime time, DateTime now) {
    String two(int v) => v.toString().padLeft(2, '0');
    final hm = '${two(time.hour)}:${two(time.minute)}';
    final sameDay =
        time.year == now.year && time.month == now.month && time.day == now.day;
    return sameDay ? hm : '${time.month}月${time.day}日 $hm';
  }

  String _label(DateTime now) {
    final status = _statusLabel(now);
    final lead = prefix;
    return lead == null || lead.isEmpty ? status : '$lead · $status';
  }

  String _statusLabel(DateTime now) {
    final time = updatedAt;
    if (time == null) {
      if (refreshing) return loadingLabel;
      if (!failed) return '尚未更新';
      final failure = failureMessage;
      return failure == null || failure.isEmpty ? '获取失败' : '获取失败 · $failure';
    }
    final base = '${formatUpdatedAt(time, now)} 更新';
    if (refreshing) return '$base · 正在刷新';
    if (failed) {
      final failure = failureMessage;
      return '$base · ${failure == null || failure.isEmpty ? '刷新失败' : failure}';
    }
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final baseColor = color ?? cs.onSurfaceVariant;
    final textColor = failed && !refreshing ? cs.error : baseColor;
    final style = context.appText.meta.copyWith(
      color: textColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final statusIcon = failed
        ? Icons.error_outline_rounded
        : updatedAt == null
        ? Icons.schedule_rounded
        : Icons.check_circle_outline_rounded;

    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          if (refreshing)
            SizedBox(
              width: 12,
              height: 12,
              child: CampusSpinner(color: baseColor),
            )
          else
            Icon(statusIcon, size: 15, color: textColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _label(now ?? DateTime.now()),
              style: style,
              maxLines: failed ? 3 : 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (onRefresh != null)
            Tooltip(
              message: refreshTooltip,
              child: TextButton.icon(
                onPressed: refreshing ? null : onRefresh,
                style: TextButton.styleFrom(
                  foregroundColor: color ?? cs.primary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(failed && !refreshing ? '重试' : '刷新'),
              ),
            ),
        ],
      ),
    );
  }
}
