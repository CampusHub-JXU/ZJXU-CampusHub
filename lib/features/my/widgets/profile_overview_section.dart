import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/app_surface_style.dart';
import '../../../shared/widgets/app_tile_surface.dart';
import '../profile_overview.dart';

/// 「我的」页的紧凑学习概览区块：只读呈现本地缓存汇总（GPA / 均分 /
/// 已获学分 / 一卡通余额），不主动发起网络请求。
class ProfileOverviewSection extends StatefulWidget {
  const ProfileOverviewSection({
    super.key,
    required this.enabled,
    this.loader,
    this.now,
  });

  /// 统一认证或教务任一域已登录时为 true；双域均未登录时静默隐藏、不加载。
  final bool enabled;

  /// 缓存恢复函数：生产由 `app/` 组合层注入 `restoreProfileOverview`，
  /// 测试可直接注入假实现；为 null 时返回空概览。
  final Future<ProfileOverview> Function()? loader;

  /// 测试注入点：当前时间，用于相对更新时间文案。
  final DateTime Function()? now;

  @override
  State<ProfileOverviewSection> createState() => _ProfileOverviewSectionState();
}

class _ProfileOverviewSectionState extends State<ProfileOverviewSection> {
  ProfileOverview? _overview;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(covariant ProfileOverviewSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      if (oldWidget.enabled) {
        ++_loadGeneration;
        _overview = null;
      }
      return;
    }
    if (!oldWidget.enabled && widget.enabled) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    ProfileOverview result;
    try {
      final load = widget.loader;
      result = load == null ? const ProfileOverview() : await load();
    } catch (_) {
      result = const ProfileOverview();
    }
    if (!mounted || generation != _loadGeneration || !widget.enabled) return;
    setState(() => _overview = result);
  }

  @override
  Widget build(BuildContext context) {
    final overview = _overview;
    if (!widget.enabled || overview == null) {
      return const SizedBox.shrink();
    }

    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.control);
    final latestAt = _latestTimestamp(overview);

    return AppHardTileShell(
      radius: AppRadius.control,
      child: AppTileSurface(
        borderRadius: radius,
        padding: const EdgeInsets.all(14),
        blurred: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  '学习概览',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.appText.group,
                ),
                if (!overview.isEmpty && overview.termLabel != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      overview.termLabel!,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.appText.meta,
                    ),
                  ),
                ],
              ],
            ),
            if (overview.isEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                '暂无缓存数据，打开成绩、学业进度或一卡通后会自动汇总',
                style: context.appText.meta.copyWith(color: cs.outline),
              ),
            ] else ...[
              const SizedBox(height: AppSpacing.md),
              _buildStatGrid(context, cs, overview),
              if (latestAt != null) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  _formatFreshness(latestAt, (widget.now ?? DateTime.now)()),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.appText.meta.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStatGrid(
    BuildContext context,
    ColorScheme cs,
    ProfileOverview overview,
  ) {
    final gpa = overview.gpa;
    final avg = overview.averageScore;
    final earned = overview.earnedCredits;
    final required = overview.requiredCredits;
    final balance = overview.cardBalance;

    final gpaText = gpa != null ? gpa.toStringAsFixed(2) : '--';
    final avgText = avg != null ? avg.toStringAsFixed(1) : '--';
    final creditsText = earned != null
        ? (required != null
              ? '${_formatCompactNumber(earned)}/${_formatCompactNumber(required)}'
              : _formatCompactNumber(earned))
        : '--';
    final balanceText = balance != null ? _formatBalance(balance) : '--';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _OverviewStatCell(
                label: 'GPA',
                value: gpaText,
                valueColor: gpa != null ? cs.primary : cs.outlineVariant,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: _OverviewStatCell(
                label: '均分',
                value: avgText,
                valueColor: avg != null ? cs.onSurface : cs.outlineVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _OverviewStatCell(
                label: '已获学分',
                value: creditsText,
                valueColor: earned != null ? cs.onSurface : cs.outlineVariant,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: _OverviewStatCell(
                label: '一卡通余额',
                value: balanceText,
                valueColor: balance != null ? cs.onSurface : cs.outlineVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _formatCompactNumber(double value) {
    if (value.abs() < 0.005) return '0';
    final fixed = value.toStringAsFixed(2);
    if (!fixed.contains('.')) return fixed;
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  static String _formatBalance(double value) {
    final rounded = double.parse(value.toStringAsFixed(2));
    if (rounded == rounded.truncateToDouble()) {
      return '￥${rounded.toInt()}';
    }
    return '￥${rounded.toStringAsFixed(2)}';
  }

  static DateTime? _latestTimestamp(ProfileOverview overview) {
    final candidates = [
      overview.gradesUpdatedAt,
      overview.progressUpdatedAt,
      overview.balanceUpdatedAt,
    ].whereType<DateTime>();
    if (candidates.isEmpty) return null;
    return candidates.reduce((a, b) => a.isAfter(b) ? a : b);
  }

  static String _formatFreshness(DateTime updatedAt, DateTime now) {
    final diff = now.difference(updatedAt);
    if (diff.isNegative || diff.inMinutes < 1) {
      return '刚刚更新';
    }
    if (diff.inMinutes < 60) {
      return '更新于 ${diff.inMinutes} 分钟前';
    }
    if (diff.inHours < 24) {
      return '更新于 ${diff.inHours} 小时前';
    }
    final today = DateTime(now.year, now.month, now.day);
    final updatedDay = DateTime(updatedAt.year, updatedAt.month, updatedAt.day);
    final dayDiff = today.difference(updatedDay).inDays;
    if (dayDiff <= 1) {
      return '更新于昨天';
    }
    return '更新于 ${updatedAt.month}月${updatedAt.day}日';
  }
}

class _OverviewStatCell extends StatelessWidget {
  const _OverviewStatCell({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.appText.meta,
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: AppCompactMetricType.value.copyWith(color: valueColor),
          ),
        ),
      ],
    );
  }
}
