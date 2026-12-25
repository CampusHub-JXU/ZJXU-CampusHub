import 'dart:async';

import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/app_surface_style.dart';
import '../../../shared/widgets/app_tile_surface.dart';
import '../../../shared/widgets/refresh_status_line.dart';
import '../../../shared/widgets/skeleton_box.dart';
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

  /// 测试注入点，决定更新时间是否需要显示日期。
  final DateTime Function()? now;

  @override
  State<ProfileOverviewSection> createState() => _ProfileOverviewSectionState();
}

class _ProfileOverviewSectionState extends State<ProfileOverviewSection> {
  ProfileOverview? _overview;
  int _loadGeneration = 0;

  /// 远程刷新中：单飞去重，按钮换转圈并禁用。
  bool _refreshing = false;
  String? _failure;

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
        _refreshing = false;
        _failure = null;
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
    ProfileOverview? result;
    try {
      final load = widget.loader;
      result = load == null ? const ProfileOverview() : await load();
    } catch (_) {
      // 区分读取失败与成功读取空缓存。
    }
    if (!mounted || generation != _loadGeneration || !widget.enabled) return;
    setState(() {
      _failure = result == null ? '加载失败' : null;
      _overview = result ?? const ProfileOverview();
    });
  }

  /// 手动 / 自动共用的单飞刷新。失败时保留上一次概览，不伪造数据。
  Future<void> _refresh() async {
    final refresher = widget.refresher;
    if (refresher == null || _refreshing) return;
    final generation = _loadGeneration;
    setState(() {
      _refreshing = true;
      _failure = null;
    });
    ProfileOverview result;
    try {
      result = await refresher();
    } catch (_) {
      if (!mounted || generation != _loadGeneration || !widget.enabled) return;
      setState(() {
        _failure = '刷新失败';
        _refreshing = false;
      });
      return;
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
    if (!widget.enabled) {
      return const SizedBox.shrink();
    }

    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(CampusRadius.lg);

    return AppHardTileShell(
      radius: CampusRadius.lg,
      child: AppTileSurface(
        borderRadius: radius,
        padding: const EdgeInsets.fromLTRB(16, 8, 0, 16),
        blurred: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    '学习概览',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.appText.group,
                  ),
                ),
                if (overview != null &&
                    !overview.isEmpty &&
                    overview.termLabel != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    flex: 3,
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
                if (widget.refresher != null || _failure != null) ...[
                  if (overview == null)
                    const SizedBox.square(dimension: 48)
                  else
                    _RefreshButton(
                      refreshing: _refreshing,
                      onPressed: widget.refresher == null ? _load : _refresh,
                    ),
                ] else
                  const SizedBox(width: AppSpacing.lg),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (overview == null || (overview.isEmpty && _refreshing))
                    const Row(
                      spacing: 16,
                      children: [
                        Expanded(flex: 2, child: SkeletonBox(height: 56)),
                        Expanded(
                          flex: 3,
                          child: Column(
                            spacing: 8,
                            children: [
                              SkeletonBox(height: 20),
                              SkeletonBox(height: 20),
                              SkeletonBox(height: 20),
                            ],
                          ),
                        ),
                      ],
                    )
                  else if (overview.isEmpty)
                    Text(
                      _failure ?? '暂无数据',
                      style: context.appText.meta.copyWith(
                        color: _failure == null
                            ? cs.onSurfaceVariant
                            : cs.error,
                      ),
                    )
                  else ...[
                    _buildMetrics(cs, overview),
                    if (_failure != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      if (_latestTimestamp(overview) case final latestAt?)
                        RefreshStatusLine(
                          updatedAt: latestAt,
                          now: widget.now?.call(),
                          failed: true,
                        )
                      else
                        Text(
                          _failure!,
                          style: context.appText.meta.copyWith(color: cs.error),
                        ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetrics(ColorScheme cs, ProfileOverview overview) {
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

    final type = context.appText;
    final metrics = [
      ('均分', avgText),
      ('已获学分', creditsText),
      ('一卡通余额', balanceText),
    ];
    return Row(
      spacing: AppSpacing.lg,
      children: [
        Expanded(
          flex: 2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.xs,
            children: [
              Text('GPA', style: type.meta),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  gpaText,
                  maxLines: 1,
                  style: AppHeroType.short.copyWith(
                    color: gpa == null ? cs.onSurfaceVariant : cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          flex: 3,
          child: Column(
            spacing: AppSpacing.sm,
            children: [
              for (final (label, value) in metrics)
                Row(
                  spacing: AppSpacing.sm,
                  children: [
                    Expanded(
                      child: FittedBox(
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.scaleDown,
                        child: Text(label, style: type.meta),
                      ),
                    ),
                    Expanded(
                      flex: 1,
                      child: FittedBox(
                        alignment: Alignment.centerRight,
                        fit: BoxFit.scaleDown,
                        child: Text(
                          value,
                          maxLines: 1,
                          style: type.rowTitleStrong.copyWith(
                            color: value == '--'
                                ? cs.onSurfaceVariant
                                : cs.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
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
      return '${rounded.toInt()} 元';
    }
    return '${rounded.toStringAsFixed(2)} 元';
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
        padding: const EdgeInsets.all(AppSpacing.lg),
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
      // 48dp 热区内 24dp 图标的可见笔画宽 16dp，右侧留白与数值列同为 16dp。
      icon: const Icon(Icons.refresh_rounded, size: 24),
      tooltip: '刷新概览',
      style: IconButton.styleFrom(
        foregroundColor: cs.onSurfaceVariant,
        minimumSize: const Size.square(48),
      ),
    );
  }
}
