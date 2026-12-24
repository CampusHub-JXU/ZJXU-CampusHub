part of 'second_classroom_page.dart';

/// 第二课堂登录态提示条。
///
/// 公开活动仍可浏览；只有 `needsLogin` / 身份异常 / 协议失败时才展示动作。
class _SecondClassroomAuthBanner extends StatelessWidget {
  const _SecondClassroomAuthBanner({
    required this.state,
    required this.onLogin,
    required this.onRetry,
  });

  final SecondClassroomAuthState state;
  final VoidCallback onLogin;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (title, message, actionLabel, action) = switch (state) {
      SecondClassroomAuthState.needsLogin => (
        '登录后查看报名状态',
        '活动浏览不需要登录；登录后可直接在应用内报名并查看学时。',
        '登录统一认证',
        onLogin,
      ),
      SecondClassroomAuthState.identityMismatch => (
        '第二课堂会话身份不一致',
        '请重新登录统一认证，避免显示其他账号的报名状态。',
        '重新登录',
        onLogin,
      ),
      SecondClassroomAuthState.failed => (
        '第二课堂会话建立失败',
        '统一认证已登录，但第二课堂没有接受本次授权；可重试。',
        '重试',
        onRetry,
      ),
      SecondClassroomAuthState.unavailable => (
        '第二课堂登录状态暂不可用',
        '网络异常，当前仅显示公开活动信息。',
        '重试',
        onRetry,
      ),
      SecondClassroomAuthState.authenticated => ('', '', '', null),
    };
    if (action == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.assignment_ind_outlined, color: cs.primary),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: context.appText.meta.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          TextButton(onPressed: action, child: Text(actionLabel)),
        ],
      ),
    );
  }
}

/// 招募状态只映射主题 container 色调：招募中 → secondaryContainer，
/// 已招满 → tertiaryContainer，其余中性。
AppStatusTone _recruitmentTone(SecondClassroomActivity activity) {
  return switch (activity.recruitmentLabel) {
    '招募中' => AppStatusTone.positive,
    '已招满' => AppStatusTone.attention,
    _ => AppStatusTone.neutral,
  };
}

class _ActivityDetailSheet extends StatelessWidget {
  const _ActivityDetailSheet({
    required this.detail,
    required this.imageUrl,
    required this.subscribed,
    required this.busy,
    required this.enrolling,
    required this.onLogin,
    required this.onEnroll,
    required this.onCancelEnroll,
    required this.onToggleSubscription,
    required this.onOpenInWeChat,
  });

  final SecondClassroomActivityDetail detail;
  final String imageUrl;
  final bool subscribed;
  final bool busy;
  final bool enrolling;
  final Future<void> Function() onLogin;
  final Future<void> Function() onEnroll;
  final Future<void> Function() onCancelEnroll;
  final Future<void> Function() onToggleSubscription;
  final VoidCallback onOpenInWeChat;

  @override
  Widget build(BuildContext context) {
    final activity = detail.activity;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    // 底部动作行是常驻主操作（立即报名 / 取消报名），必须避开系统手势导航条；
    // 键盘弹起时再叠加 viewInsets，否则按钮会贴在手势条上或被键盘顶出可点区域。
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + safeBottom + bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.86,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: ListView(
                shrinkWrap: true,
                children: [
                  _ActivityDetailImage(
                    imageUrl: imageUrl,
                    statusLabel: activity.recruitmentLabel,
                    statusTone: _recruitmentTone(activity),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    activity.title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (activity.categoryName.isNotEmpty)
                        AppStatusTag(activity.categoryName),
                      if (detail.hasCredit)
                        AppStatusTag(
                          '${_formatCreditHours(activity.creditHours)} 学时',
                        ),
                      if (detail.isFavorite) const AppStatusTag('已收藏'),
                      if (detail.registrationState ==
                          SecondClassroomRegistrationState.registered)
                        AppStatusTag(
                          detail.registrationStatusLabel.isEmpty
                              ? '已报名'
                              : detail.registrationStatusLabel,
                          tone: AppStatusTone.positive,
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _DetailSection(
                    children: [
                      _DetailRow(
                        icon: Icons.event_available_outlined,
                        label: '报名时间',
                        value: _formatRange(
                          activity.registrationStartAt,
                          activity.registrationEndAt,
                        ),
                      ),
                      _DetailRow(
                        icon: Icons.schedule_outlined,
                        label: '活动时间',
                        value: _formatRange(
                          activity.activityStartAt,
                          activity.activityEndAt,
                        ),
                      ),
                      _DetailRow(
                        icon: Icons.place_outlined,
                        label: '活动地点',
                        value: activity.location.isEmpty
                            ? '地点待确认'
                            : activity.location,
                      ),
                      _DetailRow(
                        icon: Icons.people_outline_rounded,
                        label: '名额',
                        value: activity.capacity > 0
                            ? '${activity.enrolledCount}/${activity.capacity} 人'
                            : '${activity.enrolledCount} 人已报名',
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _DetailSection(
                    children: [
                      _DetailRow(
                        icon: Icons.groups_outlined,
                        label: '主办组织',
                        value: activity.organizerName.isEmpty
                            ? '暂无'
                            : activity.organizerName,
                      ),
                      _DetailRow(
                        icon: Icons.how_to_reg_outlined,
                        label: '报名方式',
                        value: detail.signUpMode.isEmpty
                            ? '暂无'
                            : detail.signUpMode,
                      ),
                      _DetailRow(
                        icon: Icons.assignment_turned_in_outlined,
                        label: '报名状态',
                        value: switch (detail.registrationState) {
                          SecondClassroomRegistrationState.registered =>
                            detail.registrationStatusLabel.isEmpty
                                ? '已报名'
                                : detail.registrationStatusLabel,
                          SecondClassroomRegistrationState.notRegistered =>
                            '未报名',
                          SecondClassroomRegistrationState.unknown => '登录后查看',
                        },
                      ),
                      _DetailRow(
                        icon: Icons.school_outlined,
                        label: '学院限制',
                        value: detail.limitedCollege.isEmpty
                            ? '不限'
                            : detail.limitedCollege,
                      ),
                      _DetailRow(
                        icon: Icons.badge_outlined,
                        label: '年级限制',
                        value: detail.limitedGrade.isEmpty
                            ? '不限'
                            : detail.limitedGrade,
                      ),
                      _DetailRow(
                        icon: Icons.person_outline_rounded,
                        label: '联系人',
                        value: [
                          activity.contactName,
                          activity.contactPhone,
                        ].where((item) => item.isNotEmpty).join('  '),
                      ),
                    ],
                  ),
                  if (activity.summary.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    const PlainSectionHeader('活动简介'),
                    Text(
                      activity.summary,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.55,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _buildPrimaryAction(context)),
                const SizedBox(width: 10),
                Tooltip(
                  message: subscribed ? '取消开招提醒' : '订阅同名活动开招提醒',
                  child: Material(
                    color: subscribed
                        ? cs.primaryContainer
                        : cs.surfaceContainerHighest,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(AppRadius.control),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      splashFactory: InkRipple.splashFactory,
                      onTap: busy ? null : onToggleSubscription,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: busy
                            ? const Center(
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : Icon(
                                subscribed
                                    ? Icons.notifications_active_rounded
                                    : Icons.notifications_active_outlined,
                                size: 20,
                                color: subscribed
                                    ? cs.onPrimaryContainer
                                    : cs.onSurfaceVariant,
                              ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: '微信版',
                  child: Material(
                    color: cs.surfaceContainerHighest,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(AppRadius.control),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      splashFactory: InkRipple.splashFactory,
                      onTap: onOpenInWeChat,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Icon(
                          Icons.open_in_new_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryAction(BuildContext context) {
    final activity = detail.activity;
    final state = detail.registrationState;

    if (state == SecondClassroomRegistrationState.unknown) {
      return FilledButton.icon(
        onPressed: enrolling ? null : onLogin,
        icon: enrolling
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.login_rounded),
        label: const Text('登录后报名'),
      );
    }

    if (state == SecondClassroomRegistrationState.registered) {
      if (activity.hasCheckedIn) {
        return FilledButton.tonalIcon(
          onPressed: null,
          icon: const Icon(Icons.verified_outlined),
          label: const Text('已报名并签到'),
        );
      }
      return OutlinedButton.icon(
        onPressed: enrolling ? null : onCancelEnroll,
        icon: enrolling
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.event_busy_outlined),
        label: const Text('取消报名'),
      );
    }

    final needsForm = detail.requiresRegistrationForm == true;
    final canEnroll = detail.isInRegistrationTime && !activity.isFull;
    if (!canEnroll) {
      final disabledLabel = activity.isFull
          ? '已招满'
          : activity.recruitmentLabel == '招募中'
          ? '暂不可报名'
          : activity.recruitmentLabel;
      return FilledButton.icon(
        onPressed: null,
        icon: const Icon(Icons.block_outlined),
        label: Text(disabledLabel),
      );
    }

    return FilledButton.icon(
      onPressed: enrolling ? null : onEnroll,
      icon: enrolling
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              needsForm ? Icons.assignment_outlined : Icons.how_to_reg_rounded,
            ),
      label: Text(needsForm ? '填表报名' : '立即报名'),
    );
  }
}

class _SubscriptionSheet extends StatelessWidget {
  const _SubscriptionSheet({
    required this.activities,
    required this.onOpen,
    required this.onRemove,
    required this.onManageRules,
  });

  final List<SecondClassroomActivity> activities;
  final ValueChanged<SecondClassroomActivity> onOpen;
  final ValueChanged<SecondClassroomActivity> onRemove;

  /// 「关键词订阅规则」入口：管理页保持独立路由，弹层只作中转。
  final VoidCallback onManageRules;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.pageMargin,
        0,
        AppSpacing.pageMargin,
        AppSpacing.lg,
      ),
      // 内容（订阅列表 + 通知说明）整体滚动，短屏 / 大字号下不溢出；高度仍受
      // 底部弹层自身的可用空间约束。
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PlainSectionHeader(
                activities.isEmpty ? '已订阅活动名' : '已订阅活动名 · ${activities.length}',
              ),
              if (activities.isEmpty)
                const AppEmptyView(
                  title: '暂无订阅活动',
                  message: '在活动卡片上点击铃铛，即可订阅同名活动的开招提醒',
                  icon: Icons.notifications_off_outlined,
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: activities.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: AppSpacing.sm),
                  itemBuilder: (context, index) {
                    final activity = activities[index];
                    return AppListTile(
                      title: activity.title,
                      meta: '同名活动开始招募时提醒',
                      onTap: () => onOpen(activity),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded),
                        tooltip: '取消开招提醒',
                        onPressed: () => onRemove(activity),
                      ),
                    );
                  },
                ),
              const SizedBox(height: AppSpacing.md),
              const PlainSectionHeader('开招提醒'),
              PlainListGroup(
                children: [
                  PlainListRow(
                    title: '关键词订阅规则',
                    subtitle: '按关键词匹配活动名，命中后发提醒',
                    onTap: onManageRules,
                  ),
                  const _NotificationChannelSettingsRow(),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '订阅按同名活动匹配，后台大约每 1 小时联网检测一次，系统调度可能延后，'
                '不保证在活动刚开招的瞬间提醒。顶部横幅是否出现，还取决于系统通知权限、'
                '本渠道的重要程度与厂商（如 HyperOS）设置，App 无法代为开启。',
                style: context.appText.meta.copyWith(
                  color: cs.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 第二课堂订阅弹层底部的系统通知入口：如实展示权限 / 渠道状态，并直达本应用
/// 「第二课堂活动提醒」渠道设置。跳转成功不代表已授权，也不保证出现横幅
/// （见 design-guidelines「系统设置快捷入口只表示打开设置页」）。
class _NotificationChannelSettingsRow extends StatefulWidget {
  const _NotificationChannelSettingsRow();

  @override
  State<_NotificationChannelSettingsRow> createState() =>
      _NotificationChannelSettingsRowState();
}

class _NotificationChannelSettingsRowState
    extends State<_NotificationChannelSettingsRow>
    with WidgetsBindingObserver {
  bool _checking = true;

  /// 真实权限查询结果；null 表示不支持或查询失败，状态未知。
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置返回后重新查询真实状态，不沿用旧值。
    if (state == AppLifecycleState.resumed) unawaited(_refreshStatus());
  }

  Future<void> _refreshStatus() async {
    bool? enabled;
    try {
      enabled = await AppNotificationService.instance
          .notificationPermissionStatus();
    } catch (_) {
      enabled = null;
    }
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = _checking
        ? '检查通知状态…'
        : switch (_enabled) {
            true => '点按打开「第二课堂活动提醒」通知渠道，可自行开启横幅 / 悬浮通知',
            false => '系统通知权限未开启，开招提醒不会显示；点按前往系统设置开启',
            null => '通知状态未知，点按前往系统设置查看',
          };
    return PlainListRow(
      title: '通知横幅设置',
      subtitle: subtitle,
      onTap: _openChannelSettings,
    );
  }

  Future<void> _openChannelSettings() async {
    final result = await SystemSettingsLauncher.instance.open(
      SystemSettingsTarget.notificationChannel,
      channelId: AppNotificationService.secondClassroomChannelId,
    );
    if (!mounted) return;
    // 命中渠道页不提示；降级 / 失败时说明真实打开的页面。
    final message = switch (result) {
      SystemSettingsOpenResult.target => null,
      SystemSettingsOpenResult.appDetails => '未能直达该通知渠道，已打开应用详情页，请在「通知」中手动查找',
      SystemSettingsOpenResult.settings => '未能直达该通知渠道，已打开系统设置首页，请手动查找',
      SystemSettingsOpenResult.unavailable => '未能打开系统设置，请手动前往系统「应用管理」调整',
    };
    if (message != null) AppFeedback.toast(context, message);
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(children: children),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final resolvedValue = value.trim().isEmpty ? '暂无' : value.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: cs.primary),
          const SizedBox(width: 9),
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Text(
              resolvedValue,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: cs.onSurfaceVariant),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.appText.secondary,
          ),
        ),
      ],
    );
  }
}

class _ActivityCover extends StatelessWidget {
  const _ActivityCover({
    required this.imageUrl,
    required this.size,
    this.statusLabel,
    this.statusTone = AppStatusTone.neutral,
  });

  final String imageUrl;
  final double size;
  final String? statusLabel;
  final AppStatusTone statusTone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: cs.surfaceContainerHighest),
            _coverImage(cs, 30),
            if (statusLabel != null && statusLabel!.isNotEmpty)
              Positioned(
                left: 6,
                bottom: 6,
                child: AppStatusTag(statusLabel!, tone: statusTone),
              ),
          ],
        ),
      ),
    );
  }

  Widget _coverImage(ColorScheme cs, double iconSize) {
    if (imageUrl.isEmpty) {
      return Icon(
        Icons.workspace_premium_outlined,
        color: cs.primary,
        size: iconSize,
      );
    }
    return Image.network(
      imageUrl,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => Icon(
        Icons.workspace_premium_outlined,
        color: cs.primary,
        size: iconSize,
      ),
    );
  }
}

/// 无缓存首次加载：静态骨架（搜索框 + chip 行 + 三张活动卡）。
class _LoadingSkeleton extends StatelessWidget {
  const _LoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.pageMargin,
        AppSpacing.md,
        AppSpacing.pageMargin,
        AppSpacing.xl,
      ),
      children: [
        const SkeletonBox(height: 52, radius: AppRadius.input),
        const SizedBox(height: AppSpacing.md),
        const Row(
          children: [
            SkeletonBox(width: 56, height: 32, radius: AppRadius.card),
            SizedBox(width: AppSpacing.sm),
            SkeletonBox(width: 80, height: 32, radius: AppRadius.card),
            SizedBox(width: AppSpacing.sm),
            SkeletonBox(width: 80, height: 32, radius: AppRadius.card),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        const RefreshStatusLine(refreshing: true, loadingLabel: '正在同步活动…'),
        const SizedBox(height: AppSpacing.md),
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.md),
          const SkeletonBox(height: 128, radius: AppRadius.card),
        ],
      ],
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return AppErrorView(
      title: '第二课堂活动加载失败',
      message: message,
      onRetry: onRetry,
    );
  }
}

class _EmptyActivityState extends StatelessWidget {
  const _EmptyActivityState();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 48),
      child: AppEmptyView(
        title: '没有匹配的活动',
        message: '试试调整筛选条件或更换关键词',
        icon: Icons.event_busy_outlined,
      ),
    );
  }
}

String _formatRange(DateTime? start, DateTime? end) {
  if (start == null && end == null) return '时间待定';
  if (start == null) return _formatDateTime(end);
  if (end == null) return _formatDateTime(start);
  if (start.year == end.year &&
      start.month == end.month &&
      start.day == end.day) {
    return '${_formatDateTime(start)}-${_formatTime(end)}';
  }
  return '${_formatDateTime(start)} 至 ${_formatDateTime(end)}';
}

String _formatDateTime(DateTime? value) {
  if (value == null) return '时间待定';
  return '${value.month}月${value.day}日 ${_formatTime(value)}';
}

String _formatTime(DateTime value) {
  return '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}

String _formatCreditHours(double value) {
  if (value == value.truncateToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(1);
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.activity,
    required this.imageUrl,
    required this.subscribed,
    required this.loading,
    this.registeredLabel,
    required this.onTap,
    required this.onSubscribe,
  });

  final SecondClassroomActivity activity;
  final String imageUrl;
  final bool subscribed;
  final bool loading;
  final String? registeredLabel;
  final VoidCallback onTap;
  final VoidCallback onSubscribe;

  @override
  Widget build(BuildContext context) {
    final capacity = activity.capacity;
    final enrolled = activity.enrolledCount;
    final progress = capacity > 0 ? (enrolled / capacity).clamp(0.0, 1.0) : 0.0;
    final subtitle = [
      activity.categoryName,
      activity.organizerName,
    ].where((item) => item.isNotEmpty).join(' · ');

    return AppCard(
      padding: const EdgeInsets.all(12),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActivityCover(
            imageUrl: imageUrl,
            size: 104,
            statusLabel: activity.recruitmentLabel,
            statusTone: _recruitmentTone(activity),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        activity.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.appText.rowTitle.copyWith(height: 1.3),
                      ),
                    ),
                    const SizedBox(width: 4),
                    _SubscribeButton(
                      subscribed: subscribed,
                      loading: loading,
                      onPressed: onSubscribe,
                    ),
                  ],
                ),
                if (subtitle.isNotEmpty ||
                    (registeredLabel != null &&
                        registeredLabel!.isNotEmpty)) ...[
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (registeredLabel != null &&
                          registeredLabel!.isNotEmpty) ...[
                        AppStatusTag(
                          registeredLabel!,
                          tone: AppStatusTone.positive,
                        ),
                        if (subtitle.isNotEmpty) const SizedBox(width: 6),
                      ],
                      if (subtitle.isNotEmpty)
                        Expanded(
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.appText.meta,
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 9),
                _MetaLine(
                  icon: Icons.event_available_outlined,
                  text:
                      '报名 ${_formatRange(activity.registrationStartAt, activity.registrationEndAt)}',
                ),
                const SizedBox(height: 4),
                _MetaLine(
                  icon: Icons.place_outlined,
                  text: activity.location.isEmpty ? '地点待确认' : activity.location,
                ),
                const SizedBox(height: 10),
                _EnrollmentBar(
                  enrolled: enrolled,
                  capacity: capacity,
                  progress: progress,
                  creditHours: activity.creditHours,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SubscribeButton extends StatelessWidget {
  const _SubscribeButton({
    required this.subscribed,
    required this.loading,
    required this.onPressed,
  });

  final bool subscribed;
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (loading) {
      return const SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return IconButton(
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      icon: Icon(
        subscribed
            ? Icons.notifications_active_rounded
            : Icons.notifications_none_rounded,
        size: 21,
      ),
      tooltip: subscribed ? '取消开招提醒' : '订阅开招提醒',
      color: subscribed ? cs.primary : cs.onSurfaceVariant,
      onPressed: onPressed,
    );
  }
}

class _EnrollmentBar extends StatelessWidget {
  const _EnrollmentBar({
    required this.enrolled,
    required this.capacity,
    required this.progress,
    required this.creditHours,
  });

  final int enrolled;
  final int capacity;
  final double progress;
  final double creditHours;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final full = capacity > 0 && enrolled >= capacity;
    final barColor = full ? cs.tertiary : cs.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              capacity > 0 ? '$enrolled/$capacity 人' : '$enrolled 人已报名',
              style: context.appText.secondary.copyWith(
                color: cs.onSurface,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            if (creditHours > 0)
              Text(
                '${_formatCreditHours(creditHours)} 学时',
                style: context.appText.secondary.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        if (capacity > 0) ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            borderRadius: BorderRadius.circular(AppRadius.control),
            backgroundColor: cs.surfaceContainerHighest,
            valueColor: AlwaysStoppedAnimation(barColor),
          ),
        ],
      ],
    );
  }
}

/// AppBar 居中双 Tab 切换：「活动广场」与「我的二课」。
class _SecondClassroomTitleTabs extends StatelessWidget {
  const _SecondClassroomTitleTabs({
    required this.selected,
    required this.myActivityCount,
    required this.onChanged,
  });

  final _SecondClassroomTab selected;
  final int myActivityCount;
  final ValueChanged<_SecondClassroomTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final mineLabel = myActivityCount > 0 ? '我的二课($myActivityCount)' : '我的二课';
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildTab(
            context,
            label: '活动广场',
            active: selected == _SecondClassroomTab.discover,
            onTap: () => onChanged(_SecondClassroomTab.discover),
          ),
          const SizedBox(width: 16),
          _buildTab(
            context,
            label: mineLabel,
            active: selected == _SecondClassroomTab.mine,
            onTap: () => onChanged(_SecondClassroomTab.mine),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(
    BuildContext context, {
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.control),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 16,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 3),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: active ? 20 : 0,
              height: 2.5,
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MyClassroomView extends StatelessWidget {
  const _MyClassroomView({
    required this.summary,
    required this.records,
    this.partialFailureHint,
    required this.onOpenActivity,
    required this.onOpenWebPortal,
  });

  final SecondClassroomMySummary? summary;
  final List<SecondClassroomMyActivityRecord> records;

  /// 学时 / 报名记录单路刷新失败的提示；null 表示两路都正常。
  final String? partialFailureHint;
  final ValueChanged<SecondClassroomMyActivityRecord> onOpenActivity;
  final VoidCallback onOpenWebPortal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final totalHours = summary?.totalHours ?? 0;
    final requiredHours = summary?.requiredHours ?? 0;
    final categories =
        summary?.categories ?? const <SecondClassroomCreditCategory>[];

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.pageMargin,
        AppSpacing.md,
        AppSpacing.pageMargin,
        28,
      ),
      children: [
        if (partialFailureHint != null) ...[
          AppBanner(
            message: partialFailureHint!,
            icon: Icons.sync_problem_outlined,
            tone: AppBannerTone.error,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    _formatCreditHours(totalHours),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    requiredHours > 0
                        ? '/ ${_formatCreditHours(requiredHours)} 学时'
                        : '已修总学时',
                    style: context.appText.secondary,
                  ),
                  const Spacer(),
                  Text('已报名 ${records.length} 项', style: context.appText.meta),
                ],
              ),
              if (summary != null &&
                  (summary!.studentName.isNotEmpty ||
                      summary!.collegeName.isNotEmpty)) ...[
                const SizedBox(height: 6),
                Text(
                  [
                    summary!.studentName,
                    summary!.collegeName,
                  ].where((s) => s.isNotEmpty).join(' · '),
                  style: context.appText.meta,
                ),
              ],
              if (categories.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final cat in categories)
                      AppStatusTag(
                        cat.requiredHours > 0
                            ? '${cat.name} ${_formatCreditHours(cat.earned)}/${_formatCreditHours(cat.requiredHours)}'
                            : '${cat.name} ${_formatCreditHours(cat.earned)}',
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        AppCard(
          onTap: onOpenWebPortal,
          child: Row(
            children: [
              Icon(Icons.public_rounded, color: cs.primary),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '社会实践与学分申请（校方平台）',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text('打开学校二课平台', style: context.appText.meta),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        PlainSectionHeader(
          records.isEmpty ? '已报名活动' : '已报名活动 · ${records.length}',
        ),
        if (records.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: AppEmptyView(
              title: '暂无已报名活动',
              message: '前往活动广场浏览并报名感兴趣的第二课堂活动',
              icon: Icons.event_available_outlined,
            ),
          )
        else
          for (final record in records) ...[
            AppCard(
              onTap: () => onOpenActivity(record),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          record.activity.title.isEmpty
                              ? '活动 #${record.activity.id}'
                              : record.activity.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.appText.rowTitle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppStatusTag(
                        record.statusLabel,
                        tone: AppStatusTone.positive,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (record.activity.creditHours > 0)
                        AppStatusTag(
                          '${_formatCreditHours(record.activity.creditHours)} 学时',
                        ),
                      if (record.hasCheckedIn)
                        const AppStatusTag('已签到', tone: AppStatusTone.positive),
                      if (record.hasCheckedOut)
                        const AppStatusTag('已签退', tone: AppStatusTone.positive),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _MetaLine(
                    icon: Icons.schedule_outlined,
                    text: _formatRange(
                      record.activity.activityStartAt,
                      record.activity.activityEndAt,
                    ),
                  ),
                  if (record.activity.location.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    _MetaLine(
                      icon: Icons.place_outlined,
                      text: record.activity.location,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
      ],
    );
  }
}
