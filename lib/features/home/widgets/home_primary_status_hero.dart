import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/preferred_campus_scope.dart';

import '../../../core/theme/app_theme_controller.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/theme/personalization_controller.dart';
import '../models/home_presentation.dart';

/// 首页无框课况。
///
/// 顶部环境行「周次 · 日期」+ 右侧通知铃 / 更新入口直接坐在页面背景上；
/// 课况文字直接叠在背景上，颜色统一走
/// [AppThemeController] 的首页文字色路径，兼容自定义背景图模式。
class HomePrimaryStatusHero extends StatelessWidget {
  const HomePrimaryStatusHero({
    super.key,
    required this.hero,
    required this.envDateText,
    required this.envStatusText,
    this.canShowUpdateAction = false,
    this.updateStatusText,
    required this.onOpenSchedule,
    required this.onNotificationTap,
    this.unreadNoticeCount = 0,
    required this.onUpdateTap,
    this.onLoginTap,
  });

  /// 官方校徽水印资源（矢量源件在 tools/brand/jxu_emblem.svg）。
  static const String _emblemAsset = 'assets/brand/jxu_emblem.png';

  final HomeHeroPresentation hero;

  /// 环境行日期文案，如「8月29日 周六」。
  final String envDateText;

  /// 环境行状态文案，如「第 3 周」/「学期已结束」；为空时省略该段
  /// （未开学时为空，「开学」语义由 Hero 倒计时唯一承担）。
  final String envStatusText;
  final bool canShowUpdateAction;

  /// 后台下载 / 就绪的非阻塞状态提示（如「后台下载中 45%」「更新已就绪，点击
  /// 安装」）；为 null 时 tooltip 保持「发现新版本」。
  final String? updateStatusText;

  /// 打开课表回调；课程类 Hero 与未开学态主体块整体可点跳转课表，
  /// 可见的「查看课表」文字入口统一放在今日段落头。
  final VoidCallback? onOpenSchedule;
  final VoidCallback onNotificationTap;

  /// 教务处通知未读数（角标；0 时隐藏）。
  final int unreadNoticeCount;
  final VoidCallback? onUpdateTap;

  /// 打开教务登录弹层；仅「登录后查看课程」态整块可点并显示「去登录」入口。
  final VoidCallback? onLoginTap;

  /// 课程大字形态的 Hero：正在上课 / 下一节课(今天) / 下一节课(今天没课)。
  bool get _isCourseKind =>
      hero.kind == HomeHeroKind.currentCourse ||
      hero.kind == HomeHeroKind.nextCourseToday ||
      hero.kind == HomeHeroKind.nextCourseUpcoming;

  /// 未开学倒计时 Hero 也可整体点进课表（下方「开学首日」预览同源），
  /// 但不渲染「查看课表」文字入口——入口由预览段落承担。
  bool get _isStatusHeroTappable =>
      onOpenSchedule != null &&
      (hero.kind == HomeHeroKind.beforeSemester ||
          hero.kind == HomeHeroKind.noCourseToday);

  bool get _isLoginHero =>
      onLoginTap != null && hero.kind == HomeHeroKind.loggedOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;
    final primaryTextColor = AppThemeController.instance.resolveHomeTextColor(
      context,
      cs.onSurface,
    );
    final secondaryTextColor = AppThemeController.instance
        .resolveHomeSecondaryTextColor(context, cs.onSurfaceVariant);
    // kicker / 「去登录」强调色：system 模式透传主题酒红，
    // 强制文字色模式（自定义背景图）下跟随可读文字色。
    final accentColor = AppThemeController.instance.resolveHomeTextColor(
      context,
      cs.primary,
    );
    final kickerColor = hero.kind == HomeHeroKind.examSoon
        ? AppThemeController.instance.resolveHomeTextColor(context, cs.error)
        : accentColor;
    final kickerText = switch (hero.kind) {
      HomeHeroKind.currentCourse => '正在上课',
      HomeHeroKind.nextCourseToday => '下一节课',
      HomeHeroKind.examSoon => '考试临近',
      HomeHeroKind.beforeSemester => '未开学',
      HomeHeroKind.semesterOver => '本学期已结束',
      HomeHeroKind.noCourseToday => '今天',
      HomeHeroKind.nextCourseUpcoming => '${hero.headline}，下一节',
      HomeHeroKind.holiday => hero.kicker ?? '放假中',
      HomeHeroKind.loggedOut => '未登录',
    };
    // kicker 去重：与环境行状态相同（如「学期已结束」）时不再重复；
    // 未开学态的「开学」语义由倒计时大字唯一承担，同样不出 kicker。
    final showKicker =
        kickerText != envStatusText && hero.kind != HomeHeroKind.beforeSemester;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildEnvRow(context, primaryTextColor),
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * .055).clamp(
            AppSpacing.xxl,
            52.0,
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable:
              PersonalizationController.instance.emblemWatermarkEnabled,
          builder: (context, enabled, child) {
            if (!enabled) return child!;
            final (fraction, limit, alpha) = switch (hero.kind) {
              HomeHeroKind.holiday => (.42, 162.0, .075),
              _ when !_isCourseKind => (.43, 166.0, .085),
              _
                  when showKicker ||
                      AppHeroType.forTitle(hero.courseName ?? hero.headline) ==
                          AppHeroType.long =>
                (.39, 150.0, .065),
              _ => (.41, 158.0, .08),
            };
            return Stack(
              fit: StackFit.passthrough,
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  top: -AppSpacing.md,
                  bottom: -AppSpacing.sm,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: LayoutBuilder(
                        builder: (context, constraints) => Align(
                          alignment: Alignment.centerRight,
                          child: Image.asset(
                            _emblemAsset,
                            width: (constraints.maxWidth * fraction).clamp(
                              0.0,
                              limit,
                            ),
                            fit: BoxFit.contain,
                            alignment: Alignment.centerRight,
                            filterQuality: FilterQuality.high,
                            color: accentColor.withValues(alpha: alpha),
                            colorBlendMode: BlendMode.srcIn,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                child!,
              ],
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showKicker) ...[
                Text(
                  kickerText,
                  style: textTheme.labelLarge!.copyWith(
                    letterSpacing: .5,
                    color: kickerColor,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_isCourseKind)
                _buildCourseHero(
                  context,
                  primaryTextColor: primaryTextColor,
                  secondaryTextColor: secondaryTextColor,
                )
              else
                _buildStatusHero(
                  context,
                  accentColor: accentColor,
                  primaryTextColor: primaryTextColor,
                  secondaryTextColor: secondaryTextColor,
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 顶部环境行：左「周次 · 日期」（如「第 5 周 · 10月2日 周五」），右更新入口 + 通知铃。
  /// 周次状态为空（未开学，语义由 Hero 倒计时承担）时省略该段。
  Widget _buildEnvRow(BuildContext context, Color primaryTextColor) {
    final cs = Theme.of(context).colorScheme;
    final envStyle = context.appText.rowTitle.copyWith(color: primaryTextColor);
    final hasStatus = envStatusText.isNotEmpty;
    final showUpdateAction = canShowUpdateAction && onUpdateTap != null;
    final actionButtonStyle = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.padded,
    );

    return Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                // 周次在前、日期在后（「第 5 周 · 10月2日 周五」）；周次为空
                // （未开学）时只剩日期。
                if (hasStatus) ...[
                  TextSpan(
                    text: envStatusText,
                    style: envStyle.copyWith(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: '  ',
                    style: envStyle.copyWith(fontWeight: FontWeight.w500),
                  ),
                ],
                TextSpan(
                  text: envDateText,
                  style: envStyle.copyWith(
                    fontWeight: hasStatus ? FontWeight.w500 : FontWeight.w600,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 4),
        if (showUpdateAction)
          _buildUpdateAction(cs, primaryTextColor, actionButtonStyle),
        _buildNotificationAction(primaryTextColor),
      ],
    );
  }

  Widget _buildNotificationAction(Color iconColor) {
    return _NotificationGlassButton(
      iconColor: iconColor,
      unreadNoticeCount: unreadNoticeCount,
      onPressed: onNotificationTap,
    );
  }

  Widget _buildUpdateAction(
    ColorScheme cs,
    Color iconColor,
    ButtonStyle buttonStyle,
  ) {
    return IconButton(
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(Icons.system_update_outlined, color: iconColor, size: 22),
          Positioned(
            right: -1,
            top: -1,
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: cs.error,
                shape: BoxShape.circle,
                border: Border.all(color: cs.onError, width: 1.2),
              ),
            ),
          ),
        ],
      ),
      onPressed: onUpdateTap,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      style: buttonStyle,
      tooltip: updateStatusText ?? '发现新版本',
    );
  }

  /// 课程类 Hero（正在上课 / 下一节课今天 / 下一节课今天没课）：
  /// 课程名（`O4` 自适应 34/28/22）→ 时间 → 地点/节次。
  /// 课程信息主体整体可点跳转课表，避免与今日段落头的「查看课表」重复。
  Widget _buildCourseHero(
    BuildContext context, {
    required Color primaryTextColor,
    required Color secondaryTextColor,
  }) {
    // 「下一节课(今天)」的倒计时大字（如「42 分钟后上课」）并入时间行；
    // 「下一节课(今天没课)」的时间行自带日期标签（如「明天 08:00」），原样展示。
    final timeLine =
        hero.kind == HomeHeroKind.nextCourseToday && hero.headline.isNotEmpty
        ? '${hero.timeText} ${hero.headline}'
        : hero.timeText;
    // `O4` 自适应课名：4 个汉字和 18 个汉字都真实存在，固定字号不是折成
    // 4 行就是截掉「（上）」「实验」这类关键后缀。
    final courseTitle = hero.courseName ?? hero.headline;
    final courseInfo = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          courseTitle,
          style: AppHeroType.forTitle(courseTitle)
              .copyWith(color: primaryTextColor),
          maxLines: AppHeroType.maxLinesFor(courseTitle),
          overflow: TextOverflow.ellipsis,
        ),
        if (timeLine != null && timeLine.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            timeLine,
            style: AppChromeType.topBar.copyWith(
              height: 1.5,
              color: primaryTextColor,
            ),
          ),
        ],
        if (hero.locationText != null) ...[
          const SizedBox(height: 12),
          _heroMetaLine(
            context,
            Icons.location_on_outlined,
            PreferredCampusScope.location(context, hero.locationText!),
            secondaryTextColor,
          ),
        ],
        if (hero.lessonText != null) ...[
          SizedBox(height: hero.locationText != null ? 8 : 12),
          _heroMetaLine(
            context,
            Icons.schedule_outlined,
            hero.lessonText!,
            secondaryTextColor,
          ),
        ],
      ],
    );

    if (onOpenSchedule == null) return courseInfo;
    return Semantics(
      button: true,
      label: '查看课表 ${hero.courseName ?? ''}',
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.control),
        onTap: onOpenSchedule,
        child: courseInfo,
      ),
    );
  }

  /// 课程 Hero 的地点 / 节次行：各占一行，避免挤在一起。
  Widget _heroMetaLine(
    BuildContext context,
    IconData icon,
    String text,
    Color color,
  ) {
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            style: context.appText.rowTitle.copyWith(
              fontWeight: FontWeight.w400,
              height: 1.5,
              color: color,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  /// 非课程类 Hero：headline 作大字，时间 / 课程名 / 地点作为副文案，
  /// 确保原有信息一项不丢。
  ///
  /// 未开学倒计时态整块可点进课表（与下方「开学首日」预览同一动作）；
  /// 未登录态整块可点打开教务登录；其余状态不承担跳转。
  Widget _buildStatusHero(
    BuildContext context, {
    required Color accentColor,
    required Color primaryTextColor,
    required Color secondaryTextColor,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          // 假期文案在第一个逗号后换行，保留两行短句的节奏。
          hero.kind == HomeHeroKind.holiday
              ? hero.headline.replaceFirst('，', '，\n')
              : hero.headline,
          style: hero.kind == HomeHeroKind.holiday
              ? textTheme.headlineLarge!.copyWith(
                  fontSize: 36,
                  height: 1.3,
                  color: primaryTextColor,
                )
              : textTheme.headlineSmall!.copyWith(
                  fontSize: 29,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: primaryTextColor,
                ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (hero.timeText != null) ...[
          const SizedBox(height: 6),
          Text(
            hero.timeText!,
            style: context.appText.rowTitle.copyWith(color: secondaryTextColor),
          ),
        ],
        if (hero.courseName != null) ...[
          const SizedBox(height: 4),
          Text(
            hero.courseName!,
            style: context.appText.rowTitle.copyWith(
              fontWeight: FontWeight.w500,
              color: secondaryTextColor,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        if (hero.locationText != null || hero.lessonText != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              if (hero.locationText != null) ...[
                Icon(
                  Icons.location_on_outlined,
                  size: 14,
                  color: secondaryTextColor,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    PreferredCampusScope.location(context, hero.locationText!),
                    style: textTheme.bodyMedium!.copyWith(
                      color: secondaryTextColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              if (hero.lessonText != null) ...[
                if (hero.locationText != null) const SizedBox(width: 12),
                Icon(
                  Icons.schedule_outlined,
                  size: 14,
                  color: secondaryTextColor,
                ),
                const SizedBox(width: 4),
                Text(
                  hero.lessonText!,
                  style: textTheme.bodyMedium!.copyWith(
                    color: secondaryTextColor,
                  ),
                ),
              ],
            ],
          ),
        ],
        if (_isLoginHero) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '去登录',
                  style: context.appText.rowTitle.copyWith(color: accentColor),
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right, size: 16, color: accentColor),
              ],
            ),
          ),
        ],
      ],
    );

    if (_isLoginHero) {
      return Semantics(
        button: true,
        label: '登录教务系统查看课程',
        excludeSemantics: true,
        child: InkWell(
          onTap: onLoginTap,
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: body,
        ),
      );
    }
    if (!_isStatusHeroTappable) return body;
    return Semantics(
      button: true,
      label: '查看课表',
      child: InkWell(
        onTap: onOpenSchedule,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: body,
      ),
    );
  }
}

class _NotificationGlassButton extends StatelessWidget {
  const _NotificationGlassButton({
    required this.iconColor,
    required this.unreadNoticeCount,
    required this.onPressed,
  });
  final Color iconColor;
  final int unreadNoticeCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: unreadNoticeCount > 0 ? '通知中心，$unreadNoticeCount 条未读' : '通知中心',
    onTap: onPressed,
    excludeSemantics: true,
    child: IconTheme.merge(
      data: IconThemeData(color: _readableIconColor(context, iconColor)),
      child: Badge(
        offset: const Offset(-7, 5),
        isLabelVisible: unreadNoticeCount > 0,
        label: IgnorePointer(child: Text('$unreadNoticeCount')),
        child: CampusGlassIconButton(
          key: const Key('home_notification_glass'),
          icon: Icons.notifications_outlined,
          label: '通知中心',
          onPressed: onPressed,
        ),
      ),
    ),
  );

  /// 铃铛自身可读性：历史「首页文字颜色」强制偏好可能把图标设成白/近黑，
  /// 与当前主题玻璃底撞色（白对白、黑对黑）。只在铃铛局部按主题表面色
  /// 估算对比度，不足时退回主题可读前景；页面其它文字与偏好不改。
  Color _readableIconColor(BuildContext context, Color color) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // 玻璃材质半透明，底色随主题表面与壁纸浮动；用主题表面色做保守估计。
    final backdrop = theme.brightness == Brightness.dark
        ? cs.surfaceContainerLow
        : cs.surfaceContainerLowest;
    final contrast = (color.computeLuminance() - backdrop.computeLuminance())
        .abs();
    if (contrast >= 0.35) return color;
    return cs.onSurface;
  }
}
