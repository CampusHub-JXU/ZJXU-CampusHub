import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/academic/schedule_constants.dart';
import '../../../core/academic/schedule_date_override.dart';
import '../../../core/academic/schedule_model.dart';
import '../../../core/academic/exam_schedule_block.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_surface_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../schedule_week_view_model.dart';
import 'schedule_course_cell.dart';
import 'schedule_day_headers.dart';
import 'schedule_date_override_editing.dart';
import 'schedule_edit_wiggle.dart';
import 'schedule_exam_cell.dart';
import 'schedule_slot_column.dart';

class ScheduleGrid extends StatefulWidget {
  const ScheduleGrid({
    super.key,
    required this.weekViewModel,
    required this.actualCurrentWeek,
    this.slotHeight = scheduleGridSlotHeight,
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

  /// 真实当前周；null 表示当前不存在"本周"（未开学或学期已结束）。
  final int? actualCurrentWeek;

  /// 纵向时间轴缩放（每节课行高，dp）；默认标准 64dp，可由右上角设置调节。
  final double slotHeight;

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

  /// Merge adjacent/overlapping same-name courses on the same day into one
  /// entry spanning the full range, then deduplicate.
  static List<CourseEntry> mergeAdjacentCourses(List<CourseEntry> courses) {
    if (courses.length <= 1) return courses;

    // 实验附表按项目给出明确的节次，自定义课程保留独立条目，不与相邻课拼接。
    final groups = <(String, String), List<CourseEntry>>{};
    final merged = <CourseEntry>[];
    for (final c in courses) {
      if (c.fromLabSchedule || c.isCustom) {
        merged.add(c);
      } else {
        (groups[(c.courseName, c.typeSymbol)] ??= []).add(c);
      }
    }
    for (final group in groups.values) {
      if (group.length == 1) {
        merged.add(group.first);
        continue;
      }

      group.sort((a, b) => a.startLesson.compareTo(b.startLesson));

      var current = group.first;
      for (var i = 1; i < group.length; i++) {
        final next = group[i];
        if (next.startLesson <= current.endLesson + 1) {
          // Merge: extend to cover next
          final newEnd = current.endLesson > next.endLesson
              ? current.endLesson
              : next.endLesson;
          current = CourseEntry(
            courseName: current.courseName,
            teacherName: current.teacherName,
            weekday: current.weekday,
            startLesson: current.startLesson,
            endLesson: newEnd,
            weekRange: current.weekRange,
            classroom: current.classroom.isNotEmpty
                ? current.classroom
                : next.classroom,
            campus: current.campus,
            typeSymbol: current.typeSymbol,
            courseCode: current.courseCode,
            hasScheduleChange:
                current.hasScheduleChange || next.hasScheduleChange,
          );
        } else {
          merged.add(current);
          current = next;
        }
      }
      merged.add(current);
    }

    return merged;
  }

  /// Deduplicate other-week courses, exclude those already in current week,
  /// and merge adjacent same-name entries.
  static List<CourseEntry> deduplicateBySlot(
    List<CourseEntry> otherCourses,
    List<CourseEntry> currentWeekCourses,
  ) {
    final currentKeys = <String>{};
    for (final c in currentWeekCourses) {
      currentKeys.add(
        '${c.courseName}|${c.typeSymbol}|${c.startLesson}|${c.endLesson}',
      );
    }

    final seen = <String>{};
    final deduped = otherCourses.where((course) {
      final key =
          '${course.courseName}|${course.typeSymbol}|${course.startLesson}|${course.endLesson}';
      if (currentKeys.contains(key)) return false;
      return seen.add(key);
    }).toList();

    return mergeAdjacentCourses(deduped);
  }

  @override
  State<ScheduleGrid> createState() => _ScheduleGridState();
}

class _ScheduleGridState extends State<ScheduleGrid> {
  final GlobalKey _scrollAreaKey = GlobalKey();
  late final ScrollController _scrollController;
  _CourseDragState? _drag;
  double _dayColumnWidth = 0;
  _ScrollHintKind _scrollHint = _ScrollHintKind.none;
  bool _hintRefreshScheduled = false;

  bool get _gesturesEnabled =>
      widget.editableWeek && widget.isEditing && widget.onCourseMoved != null;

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
    final visibleBottom = position.pixels + position.viewportDimension;
    final examScale = widget.slotHeight / scheduleGridSlotHeight;
    for (var day = 1; day <= 7; day++) {
      for (final block in widget.weekViewModel.coursesForDay(day).exams) {
        final bottom = (block.topOffset + block.height) * examScale;
        if (bottom > visibleBottom + 2) {
          return _ScrollHintKind.exam;
        }
      }
    }
    for (var day = 1; day <= 7; day++) {
      final courses = ScheduleGrid.mergeAdjacentCourses(
        widget.weekViewModel.coursesForDay(day).currentWeekCourses,
      );
      for (final course in courses) {
        final bottom = course.endLesson * widget.slotHeight;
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

  /// 手指全局坐标 → 网格内容区坐标（节次列右侧、纵向已含滚动偏移）。
  Offset? _scrollLocalOf(Offset global) {
    final box = _scrollAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(global) -
        const Offset(scheduleGridSlotColumnWidth, 0);
  }

  void _beginDrag(_PlacedCourse placement, LongPressStartDetails details) {
    final entry = placement.entry;
    final course = entry.course;
    if (!_gesturesEnabled || !entry.isCurrentWeek || course == null) return;
    // 手指在课程块内的抓点（保持按住位置 → 目标左上角 = 手指 - 抓点）。
    setState(() {
      _drag = _CourseDragState(
        entry: entry,
        span: placement.span,
        cellWidth: placement.width,
        grabOffset: details.localPosition,
        fingerLocal: details.localPosition,
        targetWeekday: course.weekday,
        targetStartLesson: course.startLesson,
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
          (((cellLeft + _dayColumnWidth / 2) / _dayColumnWidth).floor() + 1)
              .clamp(1, 7);
      drag.targetStartLesson =
          (((cellTop / widget.slotHeight) + 0.5).floor() + 1).clamp(
            1,
            maxStart,
          );
    });
  }

  void _finishDrag({required bool cancelled}) {
    final drag = _drag;
    if (drag == null) return;
    final course = drag.entry.course;
    if (course == null) {
      setState(() => _drag = null);
      return;
    }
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
              ),
              Expanded(
                child: Stack(
                  children: [
                    NotificationListener<ScrollMetricsNotification>(
                      onNotification: (_) {
                        _scheduleHintRefresh();
                        return false;
                      },
                      child: SingleChildScrollView(
                        controller: _scrollController,
                        physics: const ClampingScrollPhysics(),
                        child: CustomPaint(
                          // 极淡的节次横线（含节次列竖分隔线），只画在网格底层，
                          // 不参与内容布局。这是 v2 里唯一允许出现的辅助线：
                          // 二维时间 × 星期矩阵没有坐标线就读不出行列关系。
                          painter: _SlotGridLinePainter(
                            color: surfaces.matrixLine,
                            slotHeight: widget.slotHeight,
                          ),
                          child: Stack(
                            key: _scrollAreaKey,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ScheduleSlotColumn(
                                    slotColumnWidth:
                                        scheduleGridSlotColumnWidth,
                                    slotHeight: widget.slotHeight,
                                  ),
                                  for (int day = 1; day <= 7; day++)
                                    RepaintBoundary(
                                      child: _DayColumn(
                                        currentWeekCourses: widget.weekViewModel
                                            .coursesForDay(day)
                                            .currentWeekCourses,
                                        slotHeight: widget.slotHeight,
                                        otherWeekCourses:
                                            widget.showNonCurrentWeekCourses
                                            ? widget.weekViewModel
                                                  .coursesForDay(day)
                                                  .otherWeekCourses
                                            : const [],
                                        exams: widget.weekViewModel
                                            .coursesForDay(day)
                                            .exams,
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
                                  top:
                                      (_drag!.targetStartLesson - 1) *
                                      widget.slotHeight,
                                  width: dayColumnWidth,
                                  height:
                                      widget.slotHeight *
                                      (_drag!.entry.endLesson -
                                              _drag!.entry.startLesson +
                                              1)
                                          .clamp(1, scheduleSlotCount),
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
                                  height: widget.slotHeight * _drag!.span,
                                  child: IgnorePointer(
                                    child: ExcludeSemantics(
                                      child: _DragGhostCard(
                                        drag: _drag!,
                                        slotHeight: widget.slotHeight,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_scrollHint != _ScrollHintKind.none)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 6,
                        child: Center(
                          child: _ScrollHintPill(
                            examBelow: _scrollHint == _ScrollHintKind.exam,
                            onTap: _scrollHintTapped,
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

enum _ScrollHintKind { none, course, exam }

/// 底部「下方还有内容」提示胶囊：课表可纵向滚动时悬浮在网格底部，
/// 若折叠线以下还有考试则用 danger 语义色强调；点击直接滚到底部。
class _ScrollHintPill extends StatelessWidget {
  const _ScrollHintPill({required this.examBelow, required this.onTap});

  final bool examBelow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.appSurfaces;
    final background = examBelow ? surfaces.dangerTint : surfaces.card;
    final foreground = examBelow ? surfaces.danger : surfaces.ink2;
    final borderRadius = BorderRadius.circular(999);
    final label = examBelow ? '下方还有考试，向下滑动查看' : '下方有课程，向下滑动查看';
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: label,
      onTap: onTap,
      child: Material(
        color: background,
        elevation: 2,
        shadowColor: surfaces.ink1.withValues(alpha: 0.24),
        borderRadius: borderRadius,
        child: InkWell(
          key: const ValueKey('schedule-scroll-hint'),
          onTap: onTap,
          borderRadius: borderRadius,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(
                color: examBelow ? surfaces.danger : surfaces.matrixLine,
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: foreground,
                ),
                const SizedBox(width: 2),
                Text(
                  label,
                  style: AppScheduleType.cellRoom.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
      padding: const EdgeInsets.all(2),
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
              padding: const EdgeInsets.symmetric(horizontal: 3),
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
  const _DragGhostCard({required this.drag, required this.slotHeight});

  final _CourseDragState drag;
  final double slotHeight;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 6,
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.cell),
      child: ScheduleCourseCell(
        course: drag.entry.course!,
        span: drag.span,
        dayColumnWidth: drag.cellWidth,
        slotHeight: slotHeight,
        isCurrentWeek: true,
        isEditing: false,
        dateOverride: null,
      ),
    );
  }
}

class _DayColumn extends StatelessWidget {
  const _DayColumn({
    required this.currentWeekCourses,
    required this.otherWeekCourses,
    required this.exams,
    required this.dayColumnWidth,
    required this.slotHeight,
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
  final List<CourseEntry> otherWeekCourses;
  final List<ScheduleExamBlock> exams;
  final double dayColumnWidth;
  final double slotHeight;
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
      ...exams.map(
        (block) => _DisplayCourseEntry(exam: block, isCurrentWeek: true),
      ),
    ];

    final placements = _buildCoursePlacements(displayCourses);

    return SizedBox(
      width: dayColumnWidth,
      height: slotHeight * scheduleSlotCount,
      child: Stack(
        children: [
          for (final placement in placements)
            Positioned(
              left: placement.left,
              top: placement.top,
              width: placement.width,
              height: placement.height,
              child: RepaintBoundary(child: _buildCell(context, placement)),
            ),
        ],
      ),
    );
  }

  Widget _buildCell(BuildContext context, _PlacedCourse placement) {
    final entry = placement.entry;
    final exam = entry.exam;
    if (exam != null) {
      // 考试块独立渲染：不进入课程编辑 / 调课 / override 链路。
      return ScheduleExamCell(
        block: exam,
        height: placement.height,
        dayColumnWidth: placement.width,
        slotHeight: slotHeight,
      );
    }
    final course = entry.course!;
    final editable = entry.isCurrentWeek && editEligibleWeek;
    final override = entry.isCurrentWeek
        ? overrideForCourse?.call(displayWeek, course)
        : null;
    final cell = ScheduleCourseCell(
      course: course,
      span: placement.span,
      dayColumnWidth: placement.width,
      slotHeight: slotHeight,
      isCurrentWeek: entry.isCurrentWeek,
      isEditing: isEditing && editable,
      editEligible: editable,
      editReduced: editReduced,
      dragging: identical(draggingEntry, entry),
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

  List<_PlacedCourse> _buildCoursePlacements(
    List<_DisplayCourseEntry> displayCourses,
  ) {
    if (displayCourses.isEmpty) return const [];

    final sortedCourses = [...displayCourses]
      ..sort((a, b) {
        final byStart = a.startLesson.compareTo(b.startLesson);
        if (byStart != 0) return byStart;

        if (a.isCurrentWeek != b.isCurrentWeek) {
          return a.isCurrentWeek ? -1 : 1;
        }

        final byEnd = a.endLesson.compareTo(b.endLesson);
        if (byEnd != 0) return byEnd;

        return a.courseName.compareTo(b.courseName);
      });

    final placements = <_PlacedCourse>[];
    final clusters = <List<_DisplayCourseEntry>>[];
    var currentCluster = <_DisplayCourseEntry>[];
    var clusterEnd = 0;

    for (final course in sortedCourses) {
      if (currentCluster.isEmpty || course.startLesson > clusterEnd) {
        if (currentCluster.isNotEmpty) clusters.add(currentCluster);
        currentCluster = [course];
        clusterEnd = course.endLesson;
        continue;
      }

      currentCluster.add(course);
      if (course.endLesson > clusterEnd) {
        clusterEnd = course.endLesson;
      }
    }

    if (currentCluster.isNotEmpty) clusters.add(currentCluster);

    for (final cluster in clusters) {
      placements.addAll(_buildClusterPlacements(cluster));
    }

    return placements;
  }

  List<_PlacedCourse> _buildClusterPlacements(
    List<_DisplayCourseEntry> cluster,
  ) {
    final currentEntries = cluster
        .where((entry) => entry.isCurrentWeek)
        .toList();
    final otherEntries = cluster
        .where((entry) => !entry.isCurrentWeek)
        .toList();

    if (currentEntries.isNotEmpty) {
      // Current-week courses take full width; hide non-current-week to avoid conflict
      return _buildStandardPlacements(currentEntries, dayColumnWidth);
    }

    // No current-week courses in this slot — show closest non-current-week at full width
    // Only if within 3 weeks of displayed week to avoid clutter
    if (otherEntries.isEmpty) return const [];

    var closest = otherEntries.first;
    var closestDistance = closest.weekDistanceTo(displayWeek);
    for (final entry in otherEntries.skip(1)) {
      final distance = entry.weekDistanceTo(displayWeek);
      if (distance < closestDistance) {
        closest = entry;
        closestDistance = distance;
      }
    }
    if (closestDistance > 3) return const [];

    return _buildStandardPlacements([closest], dayColumnWidth);
  }

  List<_PlacedCourse> _buildStandardPlacements(
    List<_DisplayCourseEntry> entries,
    double availableWidth,
  ) {
    if (entries.isEmpty) return const [];

    final assignments = _assignColumns(entries);
    final totalColumns = assignments.fold<int>(
      0,
      (maxColumns, assignment) => assignment.column + 1 > maxColumns
          ? assignment.column + 1
          : maxColumns,
    );
    final columnWidth = availableWidth / totalColumns;

    return assignments.map((assignment) {
      final entry = assignment.entry;
      final span = (entry.endLesson - entry.startLesson + 1).clamp(
        1,
        scheduleSlotCount - entry.startLesson + 1,
      );

      return _PlacedCourse(
        entry: entry,
        left: assignment.column * columnWidth,
        width: columnWidth,
        span: span,
        top: entry.topOffsetFor(slotHeight),
        height: entry.pixelHeightFor(slotHeight),
      );
    }).toList();
  }

  List<_ColumnAssignment> _assignColumns(List<_DisplayCourseEntry> entries) {
    final assignments = <_ColumnAssignment>[];
    final columnEndLessons = <int>[];

    for (final entry in entries) {
      var targetColumn = -1;

      for (var i = 0; i < columnEndLessons.length; i++) {
        if (columnEndLessons[i] < entry.startLesson) {
          targetColumn = i;
          break;
        }
      }

      if (targetColumn == -1) {
        targetColumn = columnEndLessons.length;
        columnEndLessons.add(entry.endLesson);
      } else {
        columnEndLessons[targetColumn] = entry.endLesson;
      }

      assignments.add(_ColumnAssignment(entry: entry, column: targetColumn));
    }

    return assignments;
  }
}

class _DisplayCourseEntry {
  const _DisplayCourseEntry({
    this.course,
    this.exam,
    required this.isCurrentWeek,
  }) : assert(course != null || exam != null, '课程或考试必须提供一个');

  /// 普通课程（与 [exam] 互斥）。
  final CourseEntry? course;

  /// 考试块（与 [course] 互斥）。
  final ScheduleExamBlock? exam;

  final bool isCurrentWeek;

  bool get isExam => exam != null;

  int get startLesson => course?.startLesson ?? exam!.startLesson;
  int get endLesson => course?.endLesson ?? exam!.endLesson;
  String get courseName => course?.courseName ?? exam!.exam.courseName;

  /// 网格内的纵向像素位置与高度：考试按连续时间轴等比换算（随 [slotHeight]
  /// 等比缩放），课程按整节。
  double topOffsetFor(double slotHeight) => exam != null
      ? exam!.topOffset * slotHeight / scheduleGridSlotHeight
      : (startLesson - 1) * slotHeight;
  double pixelHeightFor(double slotHeight) => exam != null
      ? exam!.height * slotHeight / scheduleGridSlotHeight
      : (endLesson - startLesson + 1) * slotHeight;

  int weekDistanceTo(int week) => course?.weekDistanceTo(week) ?? 0;
}

class _ColumnAssignment {
  const _ColumnAssignment({required this.entry, required this.column});

  final _DisplayCourseEntry entry;
  final int column;
}

class _PlacedCourse {
  const _PlacedCourse({
    required this.entry,
    required this.left,
    required this.width,
    required this.span,
    required this.top,
    required this.height,
  });

  final _DisplayCourseEntry entry;
  final double left;
  final double width;
  final int span;
  final double top;
  final double height;
}

/// 课表网格底层的节次分隔线：每节一条横线 + 节次列右侧一条竖线。
/// 纯装饰、不参与布局，透明度取 outlineVariant 低值，避免与课程块抢层级。
class _SlotGridLinePainter extends CustomPainter {
  const _SlotGridLinePainter({required this.color, required this.slotHeight});

  final Color color;
  final double slotHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.6;
    for (var i = 1; i < scheduleSlotCount; i++) {
      final y = i * slotHeight;
      if (y >= size.height) break;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    canvas.drawLine(
      Offset(scheduleGridSlotColumnWidth, 0),
      Offset(scheduleGridSlotColumnWidth, size.height),
      paint,
    );
  }

  @override
  bool shouldRepaint(_SlotGridLinePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.slotHeight != slotHeight;
}
