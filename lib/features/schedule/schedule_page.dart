import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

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

/// 教务登录弹层的呈现函数：返回 true 表示弹层内登录成功。
typedef ScheduleLoginPromptPresenter = Future<bool> Function(
  BuildContext context,
);

enum _ScheduleMenuAction { toggleNonCurrentWeek }

class SchedulePage extends StatefulWidget {
  const SchedulePage({super.key, @visibleForTesting this.loginPromptPresenter});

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
  late final PageController _weekPageController;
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
      loggedIn: auth.isLoggedIn,
      studentId: auth.currentStudentId,
    );
    _weekPageController = PageController(
      initialPage: _controller.displayWeek - 1,
    );
    _wiggleController = AnimationController(
      vsync: this,
      duration: ScheduleWiggleDriver.period,
    );
    ZhengfangAuth.instance.addListener(_handleAuthChanged);
    unawaited(_controller.loadDisplayPreferences());
    _controller.restoreCachedSnapshot();
    if (_controller.loggedIn || _controller.courses.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_controller.fetchSchedule());
      });
    } else {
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
    _weekPageController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleAuthChanged() {
    if (!mounted) return;
    final auth = ZhengfangAuth.instance;
    final nextLoggedIn = auth.isLoggedIn;
    final becameLoggedOut = _controller.loggedIn && !nextLoggedIn;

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
        initialWeekday: DateTime.now().weekday,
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

  void _onWeekPageChanged(int index) {
    _controller.setDisplayWeek(index + 1);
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

  Widget _buildLoginBody() => buildScheduleLoginView(
    automaticLoginPaused: _controller.automaticLoginPaused,
    onAction: () => _presentLoginPrompt(force: true),
  );

  Widget _buildScheduleBody() {
    if (_controller.loading && _controller.courses.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_controller.error != null && _controller.courses.isEmpty) {
      return AppErrorView(
        message: _controller.error,
        onRetry: _refreshScheduleOrLogin,
      );
    }
    if (_controller.courses.isEmpty) {
      return AppEmptyView(
        title: '暂无课表数据',
        message: '当前学期暂无课程安排，可在右上角切换学期查看',
        icon: Icons.calendar_month_outlined,
        actionLabel: _controller.loggedIn ? '刷新课表' : null,
        onAction: _controller.loggedIn ? _refreshScheduleOrLogin : null,
      );
    }

    return Column(
      children: [
        if (_controller.loading) const LinearProgressIndicator(minHeight: 2),
        // 编辑模式下只保留操作提示条：信息横幅先让位，避免上下叠两条
        // 大横幅挤压课表网格高度。
        if (_isEditing)
          _buildEditModeBar()
        else
          ScheduleInfoBanner(
            message: _bannerMessage(),
            updatedAt: _controller.scheduleUpdatedAt,
            loggedIn: _controller.loggedIn,
          ),
        Expanded(child: _buildWeekPager()),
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

  String? _bannerMessage() {
    final parts = <String>[?_termStatusMessage, ?_controller.infoMessage];
    if (parts.isEmpty) return null;
    return parts.join(' · ');
  }

  Widget _buildWeekPager() {
    final editReduced = AppMotion.reduced(context);
    return PageView.builder(
      controller: _weekPageController,
      physics: _isEditing
          ? const NeverScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      itemCount: scheduleWeekCount,
      onPageChanged: _onWeekPageChanged,
      itemBuilder: (context, index) {
        final week = index + 1;
        final weekViewModel = _controller.weekViewModelFor(week);
        return RepaintBoundary(
          child: ScheduleGrid(
            key: ValueKey('week-grid-$week'),
            weekViewModel: weekViewModel,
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
        return PopScope(
          // 编辑模式下系统返回先退出编辑模式，不直接退出页面。
          canPop: !_isEditing,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _exitEditMode();
          },
          child: Scaffold(
            appBar: AppAppBar(
              title: const Text('课表'),
              actions: (_controller.loggedIn || _controller.courses.isNotEmpty)
                  ? [
                      if (_controller.courseChangeNotices.isNotEmpty)
                        IconButton(
                          tooltip: '调课提醒',
                          onPressed: _showCourseChangeSheet,
                          icon: Badge(
                            label: Text(
                              _controller.courseChangeNotices.length > 99
                                  ? '99+'
                                  : '${_controller.courseChangeNotices.length}',
                            ),
                            child: const Icon(Icons.swap_horiz_rounded),
                          ),
                        ),
                      PopupMenuButton<int>(
                        icon: const Icon(Icons.calendar_today),
                        tooltip: '切换学期',
                        onSelected: (value) {
                          _exitEditMode();
                          _controller.switchTerm(value);
                          if (_weekPageController.hasClients) {
                            _weekPageController.jumpToPage(
                              _controller.displayWeek - 1,
                            );
                          }
                          unawaited(_controller.fetchSchedule());
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 3, child: Text('第一学期')),
                          PopupMenuItem(value: 12, child: Text('第二学期')),
                        ],
                      ),
                      if (_controller.loggedIn)
                        IconButton(
                          key: const ValueKey('schedule-add-custom-course'),
                          tooltip: '添加自定义课程',
                          icon: const Icon(Icons.add_rounded),
                          onPressed: _openAddCustomCourse,
                        ),
                      IconButton(
                        tooltip: '刷新课表',
                        icon: const Icon(Icons.refresh),
                        onPressed: _refreshScheduleOrLogin,
                      ),
                      PopupMenuButton<_ScheduleMenuAction>(
                        tooltip: '更多操作',
                        icon: const Icon(Icons.more_vert),
                        onSelected: (action) {
                          switch (action) {
                            case _ScheduleMenuAction.toggleNonCurrentWeek:
                              unawaited(
                                _controller.setShowNonCurrentWeekCourses(
                                  !_controller.showNonCurrentWeekCourses,
                                ),
                              );
                          }
                        },
                        itemBuilder: (context) {
                          final showNonCurrent =
                              _controller.showNonCurrentWeekCourses;
                          final cs = Theme.of(context).colorScheme;
                          return [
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
                                          : Icons
                                                .check_box_outline_blank_rounded,
                                      size: 20,
                                      color: showNonCurrent
                                          ? cs.primary
                                          : cs.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: AppSpacing.md),
                                    const Text('显示非本周课程'),
                                  ],
                                ),
                              ),
                            ),
                          ];
                        },
                      ),
                    ]
                  : null,
            ),
            body: (_controller.loggedIn || _controller.courses.isNotEmpty)
                ? _buildScheduleBody()
                : _buildLoginBody(),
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
