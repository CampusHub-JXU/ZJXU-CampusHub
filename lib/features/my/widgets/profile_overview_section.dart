import 'dart:async';

import 'package:campus_ui/campus_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/app_surface_style.dart';
import '../../../shared/widgets/app_tile_surface.dart';
import '../profile_overview.dart';

/// 「我的」页的紧凑学习概览区块：先只读呈现本地缓存汇总（GPA / 均分 /
/// 已获学分 / 一卡通余额），缓存缺失或过期时再做一次有界、去重的远程刷新。
///
/// 本组件不直接依赖其他 feature：缓存恢复与远程刷新均由 `app/` 组合层注入
/// （[loader] / [refresher]），跨 feature 的服务调用全部留在
/// `lib/app/profile_overview_loader.dart`。
class ProfileOverviewSection extends StatefulWidget {
  const ProfileOverviewSection({
    super.key,
    required this.enabled,
    this.loader,
    this.refresher,
    this.needsAutoRefresh,
    this.now,
  });

  /// 统一认证或教务任一域已登录时为 true；双域均未登录时静默隐藏、不加载。
  final bool enabled;

  /// 缓存恢复函数：生产由 `app/` 组合层注入 `restoreProfileOverview`，
  /// 测试可直接注入假实现；为 null 时返回空概览。
  final Future<ProfileOverview> Function()? loader;

  /// 远程刷新函数：生产注入 `refreshProfileOverview`，只拉取已登录域。
  /// 为 null 时手动刷新按钮不出现、自动刷新不触发。
  final Future<ProfileOverview> Function()? refresher;

  /// 自动刷新判定：缓存恢复后调用一次，返回 true 才触发一次远程刷新。
  /// 为 null 时不做自动刷新（仅保留手动刷新能力）。
  final bool Function(ProfileOverview overview)? needsAutoRefresh;

  /// 测试注入点：当前时间，用于相对更新时间文案。
  final DateTime Function()? now;

  @override
  State<ProfileOverviewSection> createState() => _ProfileOverviewSectionState();
}

class _ProfileOverviewSectionState extends State<ProfileOverviewSection> {
  ProfileOverview? _overview;
  int _loadGeneration = 0;

  /// 远程刷新中：单飞去重，按钮换转圈并禁用。
  bool _refreshing = false;

  /// 本 State 生命周期内是否已尝试过自动刷新。State 由身份 key 驱动重建，
  /// 因此同一次会话中同一身份最多自动拉取一次。
  bool _autoRefreshAttempted = false;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      unawaited(_bootstrap());
    }
  }

  @override
  void didUpdateWidget(covariant ProfileOverviewSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      if (oldWidget.enabled) {
        ++_loadGeneration;
        _overview = null;
        _autoRefreshAttempted = false;
      }
      return;
    }
    if (!oldWidget.enabled && widget.enabled) {
      _autoRefreshAttempted = false;
      unawaited(_bootstrap());
    }
  }

  /// 第一步恢复磁盘缓存（瞬时可见），第二步按需远程刷新一次。
  Future<void> _bootstrap() async {
    await _load();
    if (!mounted || !widget.enabled || _autoRefreshAttempted) return;
    final overview = _overview;
    if (overview == null) return;
    final needs = widget.needsAutoRefresh?.call(overview) ?? false;
    if (!needs || widget.refresher == null) return;
    _autoRefreshAttempted = true;
    await _refresh();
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

  /// 手动 / 自动共用的单飞刷新。失败时保留上一次概览，不伪造数据。
  Future<void> _refresh() async {
    final refresher = widget.refresher;
    if (refresher == null || _refreshing) return;
    final generation = _loadGeneration;
    setState(() => _refreshing = true);
    ProfileOverview result;
    try {
      result = await refresher();
    } catch (_) {
      result = _overview ?? const ProfileOverview();
    }
    if (!mounted || generation != _loadGeneration || !widget.enabled) return;
    setState(() {
      _overview = result;
      _refreshing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final overview = _overview;
    if (!widget.enabled || overview == null) {
      return const SizedBox.shrink();
    }

    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(CampusRadius.lg);
    final latestAt = _latestTimestamp(overview);

    return AppHardTileShell(
      radius: CampusRadius.lg,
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
                ] else
                  const Spacer(),
                if (widget.refresher != null) ...[
                  const SizedBox(width: AppSpacing.xs),
                  _RefreshButton(refreshing: _refreshing, onPressed: _refresh),
                ],
              ],
            ),
            if (overview.isEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _refreshing ? '正在获取数据…' : '暂无缓存数据，打开成绩、学业进度或一卡通后会自动汇总',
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

/// 标题行尾的手动刷新按钮：刷新中换成小转圈并禁用。
class _RefreshButton extends StatelessWidget {
  const _RefreshButton({required this.refreshing, required this.onPressed});

  final bool refreshing;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (refreshing) {
      return Padding(
        key: const Key('profile_overview_refreshing'),
        padding: const EdgeInsets.all(10),
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(cs.primary),
          ),
        ),
      );
    }
    return IconButton(
      key: const Key('profile_overview_refresh'),
      onPressed: () => unawaited(onPressed()),
      icon: const Icon(Icons.refresh_rounded, size: 18),
      tooltip: '刷新概览',
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
    );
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
