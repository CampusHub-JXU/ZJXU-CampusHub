import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../../core/academic/exam_schedule_block.dart';
import '../../../core/academic/schedule_constants.dart';
import '../../../core/academic/schedule_date_override.dart';
import '../../../core/academic/schedule_model.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_surface_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../schedule_week_view_model.dart';
import 'schedule_course_cell.dart';
import 'schedule_day_headers.dart';
import 'schedule_date_override_editing.dart';
import 'schedule_edit_wiggle.dart';
import 'schedule_exam_sheet.dart';
import 'schedule_slot_column.dart';

class ScheduleGrid extends StatefulWidget {
  const ScheduleGrid({
    super.key,
    required this.weekViewModel,
    required this.actualCurrentWeek,
    this.axisHeight = scheduleAxisHeightDefault,
    this.bottomInset = 0,
    this.onSelectDay,
    this.selectedDay,
    this.showNonCurrentWeekCourses = true,
    this.isEditing = false,
    this.editReduced = false,
    this.wiggleListenable,
    this.overrideForCourse,
    this.onCourseLongPress,
    this.onCourseEditRequested,
    this.onCourseRevertRequested,
    this.onCustomCourseDeleteRequested,
    this.onCourseMoved,
  });

  final ScheduleWeekViewModel weekViewModel;
  final double axisHeight;
  final double bottomInset;
  final ValueChanged<int>? onSelectDay;
  final int? selectedDay;

  /// 真实当前周；null 表示当前不存在"本周"（未开学或学期已结束）。
  final int? actualCurrentWeek;

  /// 是否展示非本周课程（关闭时仅渲染当前周课程）。
  final bool showNonCurrentWeekCourses;

  /// 页面级编辑模式：本周有效课程抖动 / 高亮，且接受长按拖拽改期。
  final bool isEditing;

  /// 系统「移除动画」生效时的编辑态替代（描边高亮，不抖动）。
  final bool editReduced;

  /// 抖动共享驱动（`AnimationController`）；未处于可抖动状态可为 null。
  final Listenable? wiggleListenable;

  /// 查询展示中的课程是否已被「特定日期」编辑命中（用于「已调」徽标 /
  /// 详情弹层的回退入口）。
  final ScheduleDateOverride? Function(int week, CourseEntry course)?
  overrideForCourse;

  /// 长按本周有效课程块（进入编辑模式）。
  final void Function(int week, CourseEntry course)? onCourseLongPress;

  /// 编辑模式下点击课程块，或详情弹层「调整此日课程」。
  final void Function(int week, CourseEntry course)? onCourseEditRequested;

  /// 详情弹层「快捷回退」。返回是否已恢复（false 时弹层不关闭）。
  final Future<bool> Function(ScheduleDateOverride override)?
  onCourseRevertRequested;

  /// 详情弹层删除自定义课程。返回是否删除成功（false 时弹层保持打开）。
  final Future<bool> Function(CourseEntry course)?
  onCustomCourseDeleteRequested;

  /// 拖拽落点变更：把课程移到 `(targetWeekday, targetStartLesson)`（保持原
  /// 节数跨度）。返回保存是否成功。
  final Future<bool> Function(
    int week,
    CourseEntry course,
    int targetWeekday,
    int targetStartLesson,
  )?
  onCourseMoved;

  int get currentWeek => weekViewModel.week;

  /// 该页展示的周是否就是真实「本周」——只有本周课程参与编辑交互。
  bool get editableWeek =>
      actualCurrentWeek != null && currentWeek == actualCurrentWeek;

  @override
  State<ScheduleGrid> createState() => _ScheduleGridState();
}

enum _ScrollHintKind { none, course, exam }

class _ScheduleGridState extends State<ScheduleGrid> {
  ScheduleAxis get axis => ScheduleAxis(widget.axisHeight);
  final GlobalKey _scrollAreaKey = GlobalKey();
  _CourseDragState? _drag;
  double _dayColumnWidth = 0;

  bool get _gesturesEnabled =>
      widget.editableWeek && widget.isEditing && widget.onCourseMoved != null;

  /// 手指全局坐标 → 网格内容区坐标（节次列右侧、纵向已含滚动偏移）。
  late final ScrollController _scrollController;
  _ScrollHintKind _scrollHint = _ScrollHintKind.none;
  bool _hintRefreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_scheduleHintRefresh);
    _scheduleHintRefresh();
  }

  @override
  void didUpdateWidget(covariant ScheduleGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.weekViewModel != widget.weekViewModel ||
        oldWidget.axisHeight != widget.axisHeight ||
        oldWidget.bottomInset != widget.bottomInset ||
        oldWidget.showNonCurrentWeekCourses !=
            widget.showNonCurrentWeekCourses) {
      _scheduleHintRefresh();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_scheduleHintRefresh);
    _scrollController.dispose();
    super.dispose();
  }

  /// 首帧 / 滚动 / 数据变化后重新评估「下方还有内容」的滚动提示。
  void _scheduleHintRefresh() {
    if (_hintRefreshScheduled) return;
    _hintRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _hintRefreshScheduled = false;
      if (!mounted || !_scrollController.hasClients) return;
      final next = _computeScrollHint(_scrollController.position);
      if (next == _scrollHint) return;
      setState(() => _scrollHint = next);
    });
  }

  /// 只有折叠线以下确实存在**本周**课程或考试块时才提示：
  /// 下方有考试 → exam；否则下方有本周课程 → course；只剩空行 / 非本周
  /// 课程或已经滚到底 → none。
  _ScrollHintKind _computeScrollHint(ScrollPosition position) {
    final visibleBottom =
        position.pixels + position.viewportDimension - widget.bottomInset;

    for (var day = 1; day <= 7; day++) {
      for (final block in widget.weekViewModel.coursesForDay(day).exams) {
        final bottom = axis.project(
          (block.topOffset + block.height) * axis.row / block.slotHeight,
          end: true,
        );
        if (bottom > visibleBottom + 2) {
          return _ScrollHintKind.exam;
        }
      }
    }
    for (var day = 1; day <= 7; day++) {
      final courses = widget.weekViewModel
          .coursesForDay(day)
          .currentWeekCourses;
      for (final course in courses) {
        final bottom =
            axis.top(course.startLesson) +
            axis.height(
              course.startLesson,
              course.endLesson - course.startLesson + 1,
            );
        if (bottom > visibleBottom + 2) return _ScrollHintKind.course;
      }
    }
    return _ScrollHintKind.none;
  }

  void _scrollHintTapped() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.maxScrollExtent <= position.pixels) return;
    _scrollController.animateTo(
      position.maxScrollExtent,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Offset? _scrollLocalOf(Offset global) {
    final box = _scrollAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(global) -
        const Offset(scheduleGridSlotColumnWidth, 0);
  }

  void _beginDrag(_PlacedCourse placement, LongPressStartDetails details) {
    final entry = placement.entry;
    if (!_gesturesEnabled || !entry.isCurrentWeek) return;
    // 手指在课程块内的抓点（保持按住位置 → 目标左上角 = 手指 - 抓点）。
    setState(() {
      _drag = _CourseDragState(
        entry: entry,
        span: placement.span,
        cellWidth: placement.width,
        grabOffset: details.localPosition,
        fingerLocal: _scrollLocalOf(details.globalPosition)!,
        targetWeekday: entry.course.weekday,
        targetStartLesson: entry.course.startLesson,
      );
    });
  }

  void _updateDrag(LongPressMoveUpdateDetails details) {
    final drag = _drag;
    if (drag == null) return;
    final local = _scrollLocalOf(details.globalPosition);
    if (local == null) return;
    final cellLeft = local.dx - drag.grabOffset.dx;
    final cellTop = local.dy - drag.grabOffset.dy;
    final maxStart = scheduleSlotCount - drag.span + 1;
    setState(() {
      drag.fingerLocal = local;
      // 课程块中心落在哪一列，目标就是哪一天（列号 0..6 → 星期 1..7）；
      // 起始节按左上角吸格（行号 0..12 → 节次 1..13）。
      drag.targetWeekday =
          (((cellLeft + drag.cellWidth / 2) / _dayColumnWidth).floor() + 1)
              .clamp(1, 7);
      drag.targetStartLesson = axis.nearest(cellTop, maxStart);
    });
  }

  void _finishDrag({required bool cancelled}) {
    final drag = _drag;
    if (drag == null) return;
    final course = drag.entry.course;
    final targetWeekday = drag.targetWeekday;
    final targetStartLesson = drag.targetStartLesson;
    final moved =
        !cancelled &&
        (targetWeekday != course.weekday ||
            targetStartLesson != course.startLesson);
    setState(() => _drag = null);
    if (!moved) return;
    unawaited(
      widget.onCourseMoved?.call(
        widget.currentWeek,
        course,
        targetWeekday,
        targetStartLesson,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.appSurfaces;
    final editableWeek = widget.editableWeek;
    final hues = scheduleCourseHues(surfaces, widget.weekViewModel);
    return LayoutBuilder(
      builder: (context, constraints) {
        final dayColumnWidth =
            (constraints.maxWidth - scheduleGridSlotColumnWidth) / 7;
        _dayColumnWidth = dayColumnWidth;

        // `O1` 硬约束：二维网格内文字缩放钳制在 [0.95, 1.08]，
        // 系统拉到 130% 也不会把 3 个汉字挤成 1 个半。
        return AppTextScaleGuard.scheduleGrid(
          child: Column(
            children: [
              ScheduleDayHeaders(
                slotColumnWidth: scheduleGridSlotColumnWidth,
                dayColumnWidth: dayColumnWidth,
                currentWeek: widget.currentWeek,
                isCurrentWeek: editableWeek,
                selectedDay: editableWeek ? widget.selectedDay : null,
                onSelectDay: widget.onSelectDay,
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    NotificationListener<ScrollMetricsNotification>(
                      onNotification: (_) {
                        _scheduleHintRefresh();
                        return false;
                      },
                      child: SingleChildScrollView(
                        controller: _scrollController,
                        padding: EdgeInsets.only(bottom: widget.bottomInset),
                        physics: const ClampingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        child: CustomPaint(
                          // 极淡的节次横线（含节次列竖分隔线），只画在网格底层，
                          // 不参与内容布局。这是 v2 里唯一允许出现的辅助线：
                          // 二维时间 × 星期矩阵没有坐标线就读不出行列关系。
                          painter: _SlotGridLinePainter(
                            color: surfaces.matrixLine,
                            axis: axis,
                          ),
                          child: Stack(
                            key: _scrollAreaKey,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ScheduleSlotColumn(
                                    axis: axis,
                                    slotColumnWidth:
                                        scheduleGridSlotColumnWidth,
                                  ),
                                  for (int day = 1; day <= 7; day++)
                                    RepaintBoundary(
                                      child: _DayColumn(
                                        axis: axis,
                                        hues: hues,
                                        exams: widget.weekViewModel
                                            .coursesForDay(day)
                                            .exams,
                                        currentWeekCourses: widget.weekViewModel
                                            .coursesForDay(day)
                                            .currentWeekCourses,
                                        otherWeekCourses:
                                            widget.showNonCurrentWeekCourses
                                            ? widget.weekViewModel
                                                  .coursesForDay(day)
                                                  .otherWeekCourses
                                            : const [],
                                        dayColumnWidth: dayColumnWidth,
                                        displayWeek: widget.currentWeek,
                                        isEditing: widget.isEditing,
                                        editEligibleWeek: editableWeek,
                                        editReduced: widget.editReduced,
                                        wiggleListenable:
                                            widget.wiggleListenable,
                                        overrideForCourse:
                                            widget.overrideForCourse,
                                        draggingEntry: _drag?.entry,
                                        onCourseLongPress:
                                            widget.onCourseLongPress,
                                        onCourseEditRequested:
                                            widget.onCourseEditRequested,
                                        onCourseRevertRequested:
                                            widget.onCourseRevertRequested,
                                        onCustomCourseDeleteRequested: widget
                                            .onCustomCourseDeleteRequested,
                                        onDragStart: _gesturesEnabled
                                            ? _beginDrag
                                            : null,
                                        onDragUpdate: _gesturesEnabled
                                            ? _updateDrag
                                            : null,
                                        onDragEnd: _gesturesEnabled
                                            ? () => _commitDrag()
                                            : null,
                                        onDragCancel: _gesturesEnabled
                                            ? () => _cancelDrag()
                                            : null,
                                      ),
                                    ),
                                ],
                              ),
                              if (_drag != null) ...[
                                Positioned(
                                  left:
                                      (_drag!.targetWeekday - 1) *
                                          dayColumnWidth +
                                      scheduleGridSlotColumnWidth,
                                  top: axis.top(_drag!.targetStartLesson),
                                  width: dayColumnWidth,
                                  height: axis.height(
                                    _drag!.targetStartLesson,
                                    _drag!.span,
                                  ),
                                  child: IgnorePointer(
                                    child: _DropTargetPreview(
                                      weekday: _drag!.targetWeekday,
                                      startLesson: _drag!.targetStartLesson,
                                      endLesson:
                                          _drag!.targetStartLesson +
                                          _drag!.span -
                                          1,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left:
                                      _drag!.fingerLocal.dx -
                                      _drag!.grabOffset.dx +
                                      scheduleGridSlotColumnWidth,
                                  top:
                                      _drag!.fingerLocal.dy -
                                      _drag!.grabOffset.dy,
                                  width: _drag!.cellWidth,
                                  height: axis.height(
                                    _drag!.entry.course.startLesson,
                                    _drag!.span,
                                  ),
                                  child: IgnorePointer(
                                    child: ExcludeSemantics(
                                      child: _DragGhostCard(drag: _drag!),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_scrollHint != _ScrollHintKind.none &&
                        !widget.isEditing)
                      Positioned(
                        right: AppSpacing.sm,
                        bottom: widget.bottomInset + AppSpacing.sm,
                        child: CampusButton.icon(
                          key: const ValueKey('schedule-scroll-hint'),
                          variant: CampusButtonVariant.glass,
                          onPressed: _scrollHintTapped,
                          icon: const Icon(
                            Icons.arrow_downward_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _scrollHint == _ScrollHintKind.exam
                                ? '下方有考试'
                                : '下方有课程',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _commitDrag() => _finishDrag(cancelled: false);
  void _cancelDrag() => _finishDrag(cancelled: true);
}

/// 拖拽会话：抓点 / 手指位置 / 目标槽位。手指与目标都以「节次列右侧为
/// x 原点」的网格内容区坐标记录。
class _CourseDragState {
  _CourseDragState({
    required this.entry,
    required this.span,
    required this.cellWidth,
    required this.grabOffset,
    required this.fingerLocal,
    required this.targetWeekday,
    required this.targetStartLesson,
  });

  final _DisplayCourseEntry entry;
  final int span;
  final double cellWidth;

  /// 抓点：手指相对课程块左上角的偏移（cell 本地坐标 = 列本地坐标，
  /// 因为课程块左上角即其在列内的布局点）。
  final Offset grabOffset;

  /// 手指在网格内容区（节次列右侧）的当前位置。
  Offset fingerLocal;
  int targetWeekday;
  int targetStartLesson;
}

/// 拖拽中目标落点的半透明预览框（`周X 第a-b节`）。
class _DropTargetPreview extends StatelessWidget {
  const _DropTargetPreview({
    required this.weekday,
    required this.startLesson,
    required this.endLesson,
  });

  final int weekday;
  final int startLesson;
  final int endLesson;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.appSurfaces;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxs),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: surfaces.brand.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppRadius.cell),
          border: Border.all(
            color: surfaces.brand.withValues(alpha: 0.55),
            width: 1.4,
          ),
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
              child: Text(
                scheduleSlotLabel(weekday, startLesson, endLesson),
                style: AppScheduleType.cellRoom.copyWith(
                  color: surfaces.brand,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 手指处浮起跟随的课程卡片。
class _DragGhostCard extends StatelessWidget {
  const _DragGhostCard({required this.drag});

  final _CourseDragState drag;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 6,
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.cell),
      child: ScheduleCourseCell(
        course: drag.entry.course,
        span: drag.span,
        dayColumnWidth: drag.cellWidth,
        isCurrentWeek: true,
        isEditing: false,
        dateOverride: null,
      ),
    );
  }
}

class _DayColumn extends StatelessWidget {
  const _DayColumn({
    required this.axis,
    required this.hues,
    required this.exams,
    required this.currentWeekCourses,
    required this.otherWeekCourses,
    required this.dayColumnWidth,
    required this.displayWeek,
    required this.isEditing,
    required this.editEligibleWeek,
    required this.editReduced,
    required this.wiggleListenable,
    required this.overrideForCourse,
    required this.draggingEntry,
    required this.onCourseLongPress,
    required this.onCourseEditRequested,
    required this.onCourseRevertRequested,
    required this.onCustomCourseDeleteRequested,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  final List<CourseEntry> currentWeekCourses;
  final ScheduleAxis axis;
  final Map<CourseEntry, AppCourseHue> hues;
  final List<ScheduleExamBlock> exams;
  final List<CourseEntry> otherWeekCourses;
  final double dayColumnWidth;
  final int displayWeek;
  final bool isEditing;
  final bool editEligibleWeek;
  final bool editReduced;
  final Listenable? wiggleListenable;
  final ScheduleDateOverride? Function(int week, CourseEntry course)?
  overrideForCourse;
  final _DisplayCourseEntry? draggingEntry;
  final void Function(int week, CourseEntry course)? onCourseLongPress;
  final void Function(int week, CourseEntry course)? onCourseEditRequested;
  final Future<bool> Function(ScheduleDateOverride override)?
  onCourseRevertRequested;
  final Future<bool> Function(CourseEntry course)?
  onCustomCourseDeleteRequested;
  final void Function(_PlacedCourse placement, LongPressStartDetails details)?
  onDragStart;
  final void Function(LongPressMoveUpdateDetails details)? onDragUpdate;
  final VoidCallback? onDragEnd;
  final VoidCallback? onDragCancel;

  @override
  Widget build(BuildContext context) {
    final displayCourses = [
      ...currentWeekCourses.map(
        (course) => _DisplayCourseEntry(course: course, isCurrentWeek: true),
      ),
      ...otherWeekCourses.map(
        (course) => _DisplayCourseEntry(course: course, isCurrentWeek: false),
      ),
    ];

    final placements = _placements(displayCourses);

    return SizedBox(
      width: dayColumnWidth,
      height: axis.top(scheduleSlotCount + 1),
      child: Stack(
        children: [
          for (final placement in placements)
            Positioned(
              left: placement.left,
              top: placement.top,
              width: placement.width,
              height: placement.height,
              child: RepaintBoundary(
                child: switch (placement.item) {
                  ScheduleExamBlock block => ScheduleExamCell(exam: block.exam),
                  _DisplayCourseEntry entry => _buildCell(
                    context,
                    _PlacedCourse(
                      entry: entry,
                      width: placement.width,
                      span: entry.span,
                    ),
                  ),
                  _ => throw StateError('未知课表条目'),
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCell(BuildContext context, _PlacedCourse placement) {
    final entry = placement.entry;
    final course = entry.course;
    final editable = entry.isCurrentWeek && editEligibleWeek;
    final override = entry.isCurrentWeek
        ? overrideForCourse?.call(displayWeek, course)
        : null;
    final cell = ScheduleCourseCell(
      course: course,
      height: axis.height(course.startLesson, placement.span),
      courseHue: hues[course],
      span: placement.span,
      dayColumnWidth: placement.width,
      isCurrentWeek: entry.isCurrentWeek,
      isEditing: isEditing && editable,
      editEligible: editable,
      editReduced: editReduced,
      dragging: identical(draggingEntry?.course, course),
      wiggleListenable: wiggleListenable,
      wigglePhase: ScheduleWiggleDriver.courseWigglePhase(course),
      dateOverride: override,
      onLongPress: editable && onCourseLongPress != null
          ? () => onCourseLongPress!(displayWeek, course)
          : null,
      onRequestEdit: entry.isCurrentWeek && onCourseEditRequested != null
          ? () => onCourseEditRequested!(displayWeek, course)
          : null,
      onRequestRevert: override != null && onCourseRevertRequested != null
          ? () => onCourseRevertRequested!(override)
          : null,
      onRequestCustomDelete:
          course.isCustom && onCustomCourseDeleteRequested != null
          ? () => onCustomCourseDeleteRequested!(course)
          : null,
    );
    if (!editable || onDragStart == null) return cell;
    // 编辑模式下的按住拖动：长按手势识别器与块内 InkWell 的 tap 共存，
    // 拖起来即由这里接管（tap 自然落败）；快速点按仍走 onRequestEdit。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (details) => onDragStart!(placement, details),
      onLongPressMoveUpdate: onDragUpdate,
      onLongPressEnd: (_) => onDragEnd?.call(),
      onLongPressCancel: () => onDragCancel?.call(),
      child: cell,
    );
  }

  // 以实际绘制区间分组，包含课间考试的最小高度。每组独立复用空闲列。
  Iterable<
    ({Object item, double left, double top, double width, double height})
  >
  _placements(List<_DisplayCourseEntry> courses) sync* {
    final events = <({Object item, double top, double bottom})>[
      for (final e in exams)
        (
          item: e,
          top: axis.project(e.topOffset * axis.row / e.slotHeight),
          bottom: axis.project(
            (e.topOffset + e.height) * axis.row / e.slotHeight,
            end: true,
          ),
        ),
    ];
    // 非本周预览只填空位，优先最近三周；所有有效课程均保留。
    int distance(_DisplayCourseEntry c) =>
        c.isCurrentWeek ? 0 : c.course.weekDistanceTo(displayWeek);
    courses.sort((a, b) => distance(a).compareTo(distance(b)));
    for (final c in courses) {
      final top = axis.top(c.course.startLesson);
      final bottom = top + axis.height(c.course.startLesson, c.span);
      if (!c.isCurrentWeek &&
          (distance(c) > 3 ||
              events.any((e) => e.top < bottom && e.bottom > top))) {
        continue;
      }
      events.add((item: c, top: top, bottom: bottom));
    }
    events.sort((a, b) => a.top.compareTo(b.top));
    var i = 0;
    while (i < events.length) {
      final start = i;
      var end = events[i].bottom;
      final ends = <double>[];
      final columns = <int>[];
      do {
        final e = events[i++];
        var col = ends.indexWhere((y) => y <= e.top);
        if (col < 0) {
          col = ends.length;
          ends.add(e.bottom);
        } else {
          ends[col] = e.bottom;
        }
        columns.add(col);
        if (e.bottom > end) end = e.bottom;
      } while (i < events.length && events[i].top < end);
      final width = dayColumnWidth / ends.length;
      for (var j = start; j < i; j++) {
        final e = events[j];
        yield (
          item: e.item,
          left: columns[j - start] * width,
          top: e.top,
          width: width,
          height: e.bottom - e.top,
        );
      }
    }
  }
}

class _DisplayCourseEntry {
  const _DisplayCourseEntry({
    required this.course,
    required this.isCurrentWeek,
  });

  final CourseEntry course;
  final bool isCurrentWeek;
  int get span => (course.endLesson - course.startLesson + 1).clamp(
    1,
    scheduleSlotCount - course.startLesson + 1,
  );
}

Map<CourseEntry, AppCourseHue> scheduleCourseHues(
  AppSurfaces surfaces,
  ScheduleWeekViewModel week,
) {
  final result = Map<CourseEntry, AppCourseHue>.identity();
  for (var day = 1; day <= 7; day++) {
    for (final c in week.coursesForDay(day).currentWeekCourses) {
      final taken = {
        for (final other in result.keys)
          if (other.weekday >= day - 1 &&
              other.startLesson <= c.endLesson &&
              c.startLesson <= other.endLesson)
            result[other],
      };
      final base = surfaces.hueFor(c.courseName);
      result[c] = taken.contains(base)
          ? surfaces.hues.firstWhere(
              (h) => !taken.contains(h),
              orElse: () => base,
            )
          : base;
    }
  }
  return result;
}

class _PlacedCourse {
  const _PlacedCourse({
    required this.entry,
    required this.width,
    required this.span,
  });

  final _DisplayCourseEntry entry;
  final double width;
  final int span;
}

/// 课表网格底层的节次分隔线：每节一条横线 + 节次列右侧一条竖线。
/// 纯装饰、不参与布局，透明度取 outlineVariant 低值，避免与课程块抢层级。
class _SlotGridLinePainter extends CustomPainter {
  const _SlotGridLinePainter({required this.color, required this.axis});
  final ScheduleAxis axis;

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.6;
    for (var i = 1; i < scheduleSlotCount; i++) {
      final y = axis.top(i + 1);
      if (y >= size.height) break;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    for (var i = 0; i < 7; i++) {
      final x =
          scheduleGridSlotColumnWidth +
          i * (size.width - scheduleGridSlotColumnWidth) / 7;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_SlotGridLinePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.axis.row != axis.row;
}
