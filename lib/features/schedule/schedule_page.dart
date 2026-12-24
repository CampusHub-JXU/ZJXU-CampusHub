import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/zhengfang_auth.dart';
import '../../core/semester/semester_calendar.dart';
import '../../core/academic/schedule_date_override.dart';
import '../../core/academic/schedule_model.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_surface_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/auth_required_view.dart';
import '../../shared/widgets/glass_dialog_route.dart';
import '../../shared/widgets/login_shell.dart';
import 'controllers/schedule_page_controller.dart';
import '../../core/academic/schedule_constants.dart';
import 'widgets/schedule_change_sheet.dart';
import 'widgets/schedule_course_edit_sheet.dart';
import 'widgets/schedule_custom_course_sheet.dart';
import 'widgets/schedule_date_override_editing.dart';
import 'widgets/schedule_edit_wiggle.dart';
import 'widgets/schedule_grid.dart';
import 'widgets/schedule_info_banner.dart';
import '../../shared/widgets/app_app_bar.dart';
import 'schedule_week_view_model.dart';
import 'widgets/schedule_agenda.dart';
import 'widgets/schedule_course_cell.dart';
import 'widgets/schedule_day_headers.dart';
import 'widgets/schedule_exam_sheet.dart';
import 'widgets/schedule_glass.dart';

/// 教务登录弹层的呈现函数：返回 true 表示弹层内登录成功。
typedef ScheduleLoginPromptPresenter = Future<bool> Function(
  BuildContext context,
);

enum _ScheduleMenuAction {
  today,
  refresh,
  exams,
  height,
  courseChangeNotices,
  addCustomCourse,
  switchTermFirst,
  switchTermSecond,
  toggleNonCurrentWeek,
}

class SchedulePage extends StatefulWidget {
  const SchedulePage({
    super.key,
    this.examEntriesProvider,
    this.examRefresher,
    @visibleForTesting this.loginPromptPresenter,
  });

  final ScheduleExamEntriesProvider? examEntriesProvider;
  final ScheduleExamRefresher? examRefresher;

  /// 测试注入点：替换教务登录弹层（默认走 shared 的
  /// `showAcademicSystemLoginModal`）。生产路由不传该参数。
  @visibleForTesting
  final ScheduleLoginPromptPresenter? loginPromptPresenter;

  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage>
    with SingleTickerProviderStateMixin {
  late final SchedulePageController _controller;
  late PageController _pager;
  late final AnimationController _wiggleController;
  bool _loginPromptShown = false;
  bool _loginPromptInFlight = false;

  /// 「特定日期课程编辑」模式：长按本周课程块进入，本周块抖动 + 可拖拽改期。
  bool _isEditing = false;

  @override
  void initState() {
    super.initState();
    final auth = ZhengfangAuth.instance;
    _controller = SchedulePageController(
      examEntriesProvider: widget.examEntriesProvider,
      examRefresher: widget.examRefresher,
      loggedIn: auth.isLoggedIn,
      studentId: auth.currentStudentId,
    );
    _pager = PageController(
      keepPage: false,
      initialPage: _controller.displayWeek - 1,
    );
    _wiggleController = AnimationController(
      vsync: this,
      duration: ScheduleWiggleDriver.period,
    );
    ZhengfangAuth.instance.addListener(_handleAuthChanged);
    unawaited(_controller.loadDisplayPreferences());
    _controller.restoreCachedSnapshot(
      fallbackStudentId: auth.retainedStudentId,
    );
    if (_controller.loggedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_controller.fetchSchedule());
        unawaited(_controller.refreshExams());
      });
    } else if (_controller.courses.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt());
      });
    }
  }

  @override
  void dispose() {
    ZhengfangAuth.instance.removeListener(_handleAuthChanged);
    _wiggleController.dispose();
    _pager.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleAuthChanged() {
    if (!mounted) return;
    final auth = ZhengfangAuth.instance;
    final nextLoggedIn = auth.isLoggedIn;
    final becameLoggedOut = _controller.loggedIn && !nextLoggedIn;
    final retainedOwner = auth.retainedStudentId;

    // 被动会话过期（非用户主动登出）：保留当前课表与本地缓存不清空，只退出
    // 编辑态并在顶部轻提示需要重登。
    if (becameLoggedOut && retainedOwner != null) {
      _exitEditMode();
      _controller.markSessionExpiredRetainingCache();
      return;
    }

    // 身份（含 A→B 且 isLoggedIn 一直为 true 的切换）变化必须传给
    // controller，否则旧账号课表会留在页面上；同身份重复通知是 no-op。
    _controller.updateLoggedIn(
      nextLoggedIn,
      studentId: nextLoggedIn ? auth.currentStudentId : null,
    );

    if (becameLoggedOut) {
      // 身份已不属于本账号：编辑态一并退出，避免向新会话写编辑。
      _exitEditMode();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt(force: true));
      });
    }
  }

  void _enterEditMode() {
    if (_isEditing) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isEditing = true;
      if (!AppMotion.reduced(context)) {
        _wiggleController.repeat();
      }
    });
  }

  void _exitEditMode() {
    if (!_isEditing) return;
    setState(() {
      _isEditing = false;
      _wiggleController.stop();
    });
  }

  ScheduleDateOverride? _findOverride(int week, CourseEntry course) =>
      _controller.findOverrideForCourse(week, course);

  /// 编辑模式点击课程块 / 详情弹层「调整此日课程」：打开编辑弹层。
  Future<void> _openCourseEdit(int week, CourseEntry course) async {
    if (course.isCustom) {
      await _openEditCustomCourse(course);
      return;
    }
    final result = await AppFeedback.sheet<String>(
      context,
      scrollControlled: true,
      builder: (sheetContext) => ScheduleCourseEditSheet(
        week: week,
        course: course,
        existingOverride: _controller.findOverrideForCourse(week, course),
        onSave: _controller.saveDateOverride,
        onRevert: (override) => _revertDateOverride(override),
      ),
    );
    if (!mounted) return;
    if (result == 'saved') {
      AppFeedback.toast(context, '已调整该次课程');
    }
    // 回退 toast 由 _revertDateOverride 统一负责。
  }

  Future<void> _openAddCustomCourse() async {
    if (!_controller.loggedIn) {
      await _presentLoginPrompt(force: true);
      return;
    }
    final result = await AppFeedback.sheet<String>(
      context,
      scrollControlled: true,
      builder: (sheetContext) => ScheduleCustomCourseSheet(
        initialWeekday: _controller.selectedWeekday,
        onSave: _controller.saveCustomCourse,
      ),
    );
    if (!mounted) return;
    if (result == 'saved') {
      AppFeedback.toast(context, '已添加自定义课程');
    }
  }

  Future<void> _openEditCustomCourse(CourseEntry course) async {
    final result = await AppFeedback.sheet<String>(
      context,
      scrollControlled: true,
      builder: (sheetContext) => ScheduleCustomCourseSheet(
        existing: course,
        onSave: _controller.saveCustomCourse,
        onDelete: (target) => _deleteCustomCourse(target),
      ),
    );
    if (!mounted) return;
    if (result == 'saved') {
      AppFeedback.toast(context, '已更新自定义课程');
    }
  }

  Future<bool> _deleteCustomCourse(CourseEntry course) async {
    final ok = await _controller.deleteCustomCourse(course.customId);
    if (!mounted) return ok;
    AppFeedback.toast(context, ok ? '已删除自定义课程' : '删除失败，请稍后重试');
    return ok;
  }

  /// 拖拽落点变更：保持原节数跨度，把课程改到 (targetWeekday, targetStart)。
  Future<bool> _moveCourseToSlot(
    int week,
    CourseEntry course,
    int targetWeekday,
    int targetStartLesson,
  ) async {
    final span = course.endLesson - course.startLesson + 1;
    final start = targetStartLesson.clamp(1, scheduleSlotCount - span + 1);
    final end = (start + span - 1).clamp(1, scheduleSlotCount);
    final existing = _controller.findOverrideForCourse(week, course);
    final override = buildCourseEditOverride(
      week: week,
      course: course,
      existing: existing,
      targetWeekday: targetWeekday,
      targetStartLesson: start,
      targetEndLesson: end,
      targetClassroom: existing?.targetClassroom.isNotEmpty ?? false
          ? existing!.targetClassroom
          : course.classroom,
      targetTeacherName: existing?.targetTeacherName.isNotEmpty ?? false
          ? existing!.targetTeacherName
          : course.teacherName,
    );
    final ok = await _controller.saveDateOverride(override);
    if (!mounted) return ok;
    if (ok) {
      HapticFeedback.lightImpact();
      AppFeedback.toast(
        context,
        '已移动到${scheduleSlotLabel(targetWeekday, start, end)}',
      );
    } else {
      AppFeedback.toast(context, '调整失败，请稍后重试');
    }
    return ok;
  }

  /// 快捷回退：恢复原课。详情弹层与编辑弹层共用。
  Future<bool> _revertDateOverride(ScheduleDateOverride override) async {
    final ok = await _controller.revertDateOverride(override.id);
    if (!mounted) return ok;
    AppFeedback.toast(context, ok ? '已恢复原课' : '回退失败，请稍后重试');
    return ok;
  }

  bool get _agenda => _controller.viewMode == ScheduleViewMode.agenda;

  void _go(int week, int day, {ScheduleViewMode? mode}) {
    _exitEditMode();
    final changed = mode != null && mode != _controller.viewMode;
    if (mode != null) _controller.setViewMode(mode);
    _controller.setSelectedWeekday(day);
    _controller.setDisplayWeek(week);
    final index = _agenda ? (week - 1) * 7 + day - 1 : week - 1;
    if (changed || !_pager.hasClients) {
      _pager.dispose();
      _pager = PageController(initialPage: index, keepPage: false);
    } else {
      _pager.jumpToPage(index);
    }
  }

  void _today() => _go(_controller.currentWeek, DateTime.now().weekday);

  Future<void> _pickWeek(BuildContext anchor) async {
    final week = await showScheduleMenu<int>(
      anchor,
      width: 268,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_controller.hasCurrentWeek)
            TextButton.icon(
              onPressed: () => Navigator.of(anchor, rootNavigator: true).pop(0),
              icon: const Icon(Icons.today_rounded),
              label: const Text('回到今天'),
            ),
          for (var row = 0; row < scheduleWeekCount; row += 4)
            Row(
              children: [
                for (
                  var i = row + 1;
                  i <= row + 4 && i <= scheduleWeekCount;
                  i++
                )
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        backgroundColor: i == _controller.displayWeek
                            ? context.appSurfaces.brandTint
                            : null,
                      ),
                      onPressed: () =>
                          Navigator.of(anchor, rootNavigator: true).pop(i),
                      child: Text('第$i周'),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
    if (!mounted || week == null) return;
    if (week == 0) {
      _today();
    } else {
      _go(week, _controller.selectedWeekday);
    }
  }

  Future<void> _tools(BuildContext anchor) async {
    final action = await showScheduleMenu<_ScheduleMenuAction>(
      anchor,
      width: 230,
      right: true,
      child: Semantics(
        role: SemanticsRole.menu,
        container: true,
        explicitChildNodes: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: _buildMenuItems(context),
        ),
      ),
    );
    if (mounted && action != null) _handleMenuAction(action);
  }

  void _adjustHeight() {
    AppFeedback.sheet<void>(
      context,
      builder: (ctx) => ListenableBuilder(
        listenable: _controller,
        builder: (ctx, _) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('时间轴高度 · ${_controller.axisHeight.round()} dp / 节'),
              Slider(
                min: scheduleAxisHeightMin,
                max: scheduleAxisHeightMax,
                divisions:
                    ((scheduleAxisHeightMax - scheduleAxisHeightMin) /
                            scheduleAxisHeightStep)
                        .round(),
                value: _controller.axisHeight,
                onChanged: _controller.setAxisHeight,
              ),
              TextButton(
                onPressed: () =>
                    _controller.setAxisHeight(scheduleAxisHeightDefault),
                child: const Text('恢复默认'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _refreshScheduleOrLogin() async {
    if (!_controller.loggedIn) {
      // 未登录刷新（含错误重试）与登录引导共用同一个教务登录弹层：不再 push
      // 独立的整页 `academic-system-login` 路由。一次性提示与在途去重仍由
      // [_presentLoginPrompt] 的同名守卫承担，登录成功依旧先过身份核验。
      await _presentLoginPrompt(force: true);
      return;
    }
    await _controller.fetchSchedule(forceRefresh: true);
  }

  void _onLoginSuccess() {
    // 弹层报告成功但教务身份尚未就绪时，控制器会清空旧 owner 并返回
    // false：这里不得把它当作成功刷新，也绝不带旧 owner 发起请求。
    final accepted = _controller.onLoginSuccess(
      studentId: ZhengfangAuth.instance.currentStudentId,
    );
    if (!accepted) return;
    unawaited(_controller.fetchSchedule(forceRefresh: true));
  }

  Future<void> _presentLoginPrompt({bool force = false}) async {
    if (!mounted || _loginPromptInFlight || _controller.loggedIn) return;
    if (!force && _loginPromptShown) return;

    _loginPromptShown = true;
    _loginPromptInFlight = true;
    final ScheduleLoginPromptPresenter presenter =
        widget.loginPromptPresenter ?? showAcademicSystemLoginModal;
    final loggedIn = await presenter(context);
    _loginPromptInFlight = false;
    if (!mounted || !loggedIn) return;
    _onLoginSuccess();
  }

  Future<void> _showCourseChangeSheet() async {
    final notices = _controller.courseChangeNotices;
    if (notices.isEmpty) return;

    await showGlassModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.68,
          minChildSize: 0.38,
          maxChildSize: 0.94,
          builder: (context, scrollController) {
            return ScheduleChangeSheet(
              notices: notices,
              displayWeek: _controller.displayWeek,
              currentWeek: _controller.hasCurrentWeek
                  ? _controller.currentWeek
                  : null,
              scrollController: scrollController,
            );
          },
        );
      },
    );
  }

  /// 溢出菜单统一分发：学期切换沿用原有 jump + fetch 链路，其余动作直接
  /// 复用各按钮原来的回调，行为与直达图标时代完全一致。
  void _handleMenuAction(_ScheduleMenuAction action) {
    switch (action) {
      case _ScheduleMenuAction.today:
        _today();
      case _ScheduleMenuAction.refresh:
        unawaited(_refreshScheduleOrLogin());
      case _ScheduleMenuAction.exams:
        context.pushNamed('exam');
      case _ScheduleMenuAction.height:
        _adjustHeight();
      case _ScheduleMenuAction.courseChangeNotices:
        unawaited(_showCourseChangeSheet());
      case _ScheduleMenuAction.addCustomCourse:
        unawaited(_openAddCustomCourse());
      case _ScheduleMenuAction.switchTermFirst:
      case _ScheduleMenuAction.switchTermSecond:
        final term = action == _ScheduleMenuAction.switchTermFirst ? 3 : 12;
        if (_controller.term == term) return;
        _exitEditMode();
        _controller.switchTerm(term);
        _go(_controller.displayWeek, _controller.selectedWeekday);
        if (!_controller.loading && _controller.loggedIn) {
          unawaited(_controller.fetchSchedule());
        }
      case _ScheduleMenuAction.toggleNonCurrentWeek:
        unawaited(
          _controller.setShowNonCurrentWeekCourses(
            !_controller.showNonCurrentWeekCourses,
          ),
        );
    }
  }

  /// 统一的菜单行排版：图标 + 标签 + 可选尾注（计数 / 当前状态）。
  Widget _menuRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    String? trailingText,
    bool active = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final color = active ? cs.primary : cs.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: AppSpacing.md),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        if (trailingText != null) ...[
          const SizedBox(width: AppSpacing.md),
          Text(
            trailingText,
            style: context.appText.meta.copyWith(color: cs.error),
          ),
        ],
      ],
    );
  }

  List<PopupMenuEntry<_ScheduleMenuAction>> _buildMenuItems(
    BuildContext context,
  ) {
    final cs = Theme.of(context).colorScheme;
    final notices = _controller.courseChangeNotices;
    final showNonCurrent = _controller.showNonCurrentWeekCourses;
    final currentTerm = _controller.term;

    Widget termRow(int term, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          currentTerm == term
              ? Icons.radio_button_checked_rounded
              : Icons.radio_button_off_rounded,
          size: 20,
          color: currentTerm == term ? cs.primary : cs.onSurfaceVariant,
        ),
        const SizedBox(width: AppSpacing.md),
        Text(label),
      ],
    );

    return [
      if (_controller.hasCurrentWeek)
        PopupMenuItem(
          value: _ScheduleMenuAction.today,
          child: _menuRow(context, icon: Icons.today_outlined, label: '回到今天'),
        ),
      PopupMenuItem(
        key: const ValueKey('schedule-refresh'),
        value: _ScheduleMenuAction.refresh,
        child: _menuRow(context, icon: Icons.refresh_rounded, label: '刷新课表'),
      ),
      PopupMenuItem(
        value: _ScheduleMenuAction.exams,
        child: _menuRow(
          context,
          icon: Icons.visibility_outlined,
          label: '查看考试安排',
        ),
      ),
      const PopupMenuDivider(),
      if (notices.isNotEmpty)
        PopupMenuItem<_ScheduleMenuAction>(
          value: _ScheduleMenuAction.courseChangeNotices,
          child: _menuRow(
            context,
            icon: Icons.swap_horiz_rounded,
            label: '调课提醒',
            trailingText: notices.length > 99 ? '99+' : '${notices.length}',
          ),
        ),
      if (_controller.loggedIn)
        PopupMenuItem<_ScheduleMenuAction>(
          key: const ValueKey('schedule-add-custom-course'),
          value: _ScheduleMenuAction.addCustomCourse,
          child: _menuRow(context, icon: Icons.add_rounded, label: '添加自定义课程'),
        ),
      PopupMenuItem<_ScheduleMenuAction>(
        value: _ScheduleMenuAction.switchTermFirst,
        child: termRow(3, '第一学期'),
      ),
      PopupMenuItem<_ScheduleMenuAction>(
        value: _ScheduleMenuAction.switchTermSecond,
        child: termRow(12, '第二学期'),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: _ScheduleMenuAction.height,
        child: _menuRow(context, icon: Icons.height_rounded, label: '时间轴高度'),
      ),
      PopupMenuItem<_ScheduleMenuAction>(
        value: _ScheduleMenuAction.toggleNonCurrentWeek,
        child: Semantics(
          checked: showNonCurrent,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                showNonCurrent
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                size: 20,
                color: showNonCurrent ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.md),
              const Flexible(child: Text('显示非本周课程')),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _buildLoginBody() => buildScheduleLoginView(
    automaticLoginPaused: _controller.automaticLoginPaused,
    onAction: () => _presentLoginPrompt(force: true),
  );

  Widget _missingSchedule() {
    if (_controller.loading && _controller.courses.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_controller.error != null && _controller.courses.isEmpty) {
      return AppErrorView(
        message: _controller.error,
        onRetry: _refreshScheduleOrLogin,
      );
    }
    return AppEmptyView(
      title: '暂无课表数据',
      message: '当前学期没有可用的课表缓存，请刷新或切换学期',
      icon: Icons.calendar_month_outlined,
      actionLabel: _controller.loggedIn ? '刷新课表' : null,
      onAction: _controller.loggedIn ? _refreshScheduleOrLogin : null,
    );
  }

  Widget _buildScheduleBody() {
    final week = _controller.weekViewModelFor(_controller.displayWeek);
    final examsVisible = _hasExams(
      week,
      _agenda ? _controller.selectedWeekday : null,
    );
    return Column(
      children: [
        if (_controller.loading &&
            (_controller.courses.isNotEmpty || examsVisible))
          const LinearProgressIndicator(minHeight: 2),
        // 编辑模式下只保留操作提示条：信息横幅先让位，避免上下叠两条
        // 大横幅挤压课表网格高度。
        if (_isEditing)
          _buildEditModeBar()
        else
          ScheduleInfoBanner(
            message: _bannerMessage(examsVisible),
            updatedAt: _controller.scheduleUpdatedAt,
            loggedIn: _controller.loggedIn,
          ),
        if (_agenda)
          AppTextScaleGuard.scheduleGrid(
            child: LayoutBuilder(
              builder: (context, bounds) => ScheduleDayHeaders(
                slotColumnWidth: 0,
                dayColumnWidth: bounds.maxWidth / 7,
                currentWeek: week.week,
                isCurrentWeek:
                    _controller.hasCurrentWeek &&
                    week.week == _controller.currentWeek,
                selectedDay: _controller.selectedWeekday,
                onSelectDay: (day) => _go(week.week, day),
              ),
            ),
          ),
        Expanded(
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Positioned.fill(child: _buildPager()),
              if (!_isEditing)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    top: false,
                    child: Center(child: ScheduleExamSummary(week: week)),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 编辑模式提示条：说明交互方式 +「完成」退出。采用与表头一致的中性底面
  /// 与细分隔线，避免彩色边框卡片在课表顶部显得突兀。
  Widget _buildEditModeBar() {
    final surfaces = context.appSurfaces;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surfaces.card,
        border: Border(
          bottom: BorderSide(color: surfaces.matrixLine, width: 0.7),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.pageMargin,
          4,
          AppSpacing.xs,
          4,
        ),
        child: Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: surfaces.brand,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '按住拖动课程块调整时间，轻触编辑地点与老师',
                  style: context.appText.meta.copyWith(
                    color: surfaces.ink2,
                    height: 1.35,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            TextButton(
              key: const ValueKey('schedule-edit-done'),
              onPressed: _exitEditMode,
              style: TextButton.styleFrom(
                foregroundColor: surfaces.brand,
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                minimumSize: const Size(48, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: 6,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.tag),
                ),
                textStyle: context.appText.meta.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }

  /// 假期/开学前的状态提示，非教学周时说明真实的日期状态。
  String? get _termStatusMessage {
    if (_controller.isBeforeSemesterStart) {
      final start = SemesterCalendar.instance.semesterStartDate.value;
      final weekOne = SemesterCalendar.instance.weekOneStartDate;
      return '未开学 · ${start.month}月${start.day}日开学，第1周自${weekOne.month}月${weekOne.day}日（周一）起算';
    }
    if (_controller.isAfterSemesterEnd) {
      return '本学期教学周已结束';
    }
    return null;
  }

  String? _bannerMessage(bool examsVisible) {
    final parts = <String>[
      ?_termStatusMessage,
      ?_controller.infoMessage,
      if (examsVisible && _controller.courses.isEmpty && !_controller.loading)
        _controller.error == null
            ? '暂无课表缓存，仅显示考试信息'
            : '课表加载失败：${_controller.error}',
    ];
    if (parts.isEmpty) return null;
    return parts.join(' · ');
  }

  void _agendaDetail(int week, CourseEntry course) {
    final override = _findOverride(week, course);
    ScheduleCourseCell.showDetail(
      context,
      course,
      override: override,
      onRequestEdit: () => _openCourseEdit(week, course),
      onRequestRevert: override == null
          ? null
          : () => _revertDateOverride(override),
      onRequestCustomDelete: course.isCustom
          ? () => _deleteCustomCourse(course)
          : null,
    );
  }

  bool _hasExams(ScheduleWeekViewModel week, int? day) {
    bool hasEntries(ScheduleDayCourses d) =>
        d.exams.isNotEmpty || d.unscheduledExams.isNotEmpty;
    return week.undatedExams.isNotEmpty ||
        (day == null
            ? week.days.values.any(hasEntries)
            : hasEntries(week.coursesForDay(day)));
  }

  Widget _buildPager() {
    final editReduced = AppMotion.reduced(context);
    final agenda = _agenda;
    return PageView.builder(
      key: ValueKey(_controller.viewMode),
      controller: _pager,
      physics: _isEditing
          ? const NeverScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      itemCount: scheduleWeekCount * (agenda ? 7 : 1),
      onPageChanged: (index) {
        _controller.setDisplayWeek(agenda ? index ~/ 7 + 1 : index + 1);
        if (agenda) _controller.setSelectedWeekday(index % 7 + 1);
      },
      itemBuilder: (context, index) {
        final week = agenda ? index ~/ 7 + 1 : index + 1;
        final day = index % 7 + 1;
        final weekViewModel = _controller.weekViewModelFor(week);
        final hasExams = _hasExams(weekViewModel, agenda ? day : null);
        final bottomInset =
            MediaQuery.paddingOf(context).bottom +
            (!_isEditing && _hasExams(weekViewModel, null) ? 84.0 : 0.0);
        if (_controller.courses.isEmpty && !hasExams) return _missingSchedule();
        if (agenda) {
          return ScheduleAgendaDay(
            week: weekViewModel,
            day: day,
            hasCourses: _controller.courses.isNotEmpty,
            bottomInset: bottomInset,
            onCourse: (c) => _agendaDetail(week, c),
          );
        }
        return RepaintBoundary(
          child: ScheduleGrid(
            key: ValueKey('week-grid-$week'),
            weekViewModel: weekViewModel,
            axisHeight: _controller.axisHeight,
            bottomInset: bottomInset,
            selectedDay: _controller.selectedWeekday,
            onSelectDay: _isEditing ? null : _controller.setSelectedWeekday,
            actualCurrentWeek: _controller.hasCurrentWeek
                ? _controller.currentWeek
                : null,
            showNonCurrentWeekCourses: _controller.showNonCurrentWeekCourses,
            isEditing: _isEditing,
            editReduced: editReduced,
            wiggleListenable: _isEditing && !editReduced
                ? _wiggleController
                : null,
            overrideForCourse: _findOverride,
            onCourseLongPress: (week, course) => _enterEditMode(),
            onCourseEditRequested: _openCourseEdit,
            onCourseRevertRequested: _revertDateOverride,
            onCustomCourseDeleteRequested: _deleteCustomCourse,
            onCourseMoved: _moveCourseToSlot,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final available =
            _controller.loggedIn || _controller.courses.isNotEmpty;
        return PopScope(
          // 编辑模式下系统返回先退出编辑模式，不直接退出页面。
          canPop: !_isEditing,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _exitEditMode();
          },
          child: Scaffold(
            appBar: AppAppBar(
              leading: BackButton(
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              centerTitle: false,
              titleSpacing: 0,
              title: !available
                  ? const Text('课表')
                  : Builder(
                      builder: (anchor) => InkWell(
                        onTap: () => _pickWeek(anchor),
                        borderRadius: BorderRadius.circular(20),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '第 ${_controller.displayWeek} 周',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const Icon(Icons.expand_more, size: 19),
                            ],
                          ),
                        ),
                      ),
                    ),
              actions: available
                  ? [
                      if (_controller.hasCurrentWeek &&
                          _controller.displayWeek != _controller.currentWeek)
                        InkWell(
                          onTap: _today,
                          child: const Tooltip(
                            message: '回到今天',
                            child: Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.today_rounded, size: 20),
                            ),
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            for (final mode in ScheduleViewMode.values)
                              Semantics(
                                selected: mode == _controller.viewMode,
                                button: true,
                                child: InkWell(
                                  key: ValueKey('schedule-${mode.name}'),
                                  onTap: () => _go(
                                    _controller.displayWeek,
                                    _controller.selectedWeekday,
                                    mode: mode,
                                  ),
                                  child: Container(
                                    width: 46,
                                    height: 32,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: mode == _controller.viewMode
                                          ? context.appSurfaces.card
                                          : null,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      mode == ScheduleViewMode.week ? '周' : '日',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Builder(
                        builder: (anchor) => IconButton(
                          key: const ValueKey('schedule-more-menu'),
                          tooltip: '更多操作',
                          icon: const Icon(Icons.more_horiz_rounded),
                          onPressed: () => _tools(anchor),
                        ),
                      ),
                    ]
                  : null,
            ),
            body: available ? _buildScheduleBody() : _buildLoginBody(),
          ),
        );
      },
    );
  }
}

/// 未登录引导视图；[automaticLoginPaused] 为 true 时切换为「需要手动登录」文案。
@visibleForTesting
Widget buildScheduleLoginView({
  required bool automaticLoginPaused,
  required VoidCallback onAction,
}) => AcademicLoginRequiredView(
  automaticLoginPaused: automaticLoginPaused,
  title: '登录后查看课表',
  message: '课表刷新依赖教务系统会话，登录后即可同步最新课程数据。',
  onAction: onAction,
  icon: Icons.calendar_month_outlined,
);
