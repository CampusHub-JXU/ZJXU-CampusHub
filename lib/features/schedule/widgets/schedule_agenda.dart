import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/academic/exam_model.dart';
import '../../../core/academic/exam_schedule_block.dart';
import '../../../core/academic/schedule_constants.dart';
import '../../../core/academic/schedule_model.dart';
import '../../../core/semester/semester_calendar.dart';
import '../../../core/theme/app_surface_tokens.dart';
import '../../../shared/widgets/preferred_campus_scope.dart';
import '../schedule_week_view_model.dart';
import 'schedule_exam_sheet.dart';
import 'schedule_grid.dart';

class ScheduleAgendaDay extends StatelessWidget {
  const ScheduleAgendaDay({
    super.key,
    required this.week,
    required this.day,
    required this.onCourse,
    required this.hasCourses,
    required this.bottomInset,
  });
  final ScheduleWeekViewModel week;
  final int day;
  final bool hasCourses;
  final double bottomInset;
  final ValueChanged<CourseEntry> onCourse;

  @override
  Widget build(BuildContext context) {
    final date = SemesterCalendar.instance
        .weekStartFor(week.week)
        .add(Duration(days: day - 1));
    final data = week.coursesForDay(day);
    final hues = scheduleCourseHues(context.appSurfaces, week);
    final items = <({int minute, Widget card})>[
      for (final c in data.currentWeekCourses)
        (
          minute:
              parseExamClockMinutes(
                ScheduleSlotTimes.startTime(c.startLesson),
              ) ??
              1440,
          card: _AgendaCard(
            color: hues[c]!.foreground,
            start: ScheduleSlotTimes.startTime(c.startLesson),
            end: ScheduleSlotTimes.endTime(c.endLesson),
            name: c.courseName,
            lines: [
              [
                PreferredCampusScope.location(context, c.classroom),
                c.teacherName,
              ].where((s) => s.isNotEmpty).join(' · '),
              '第 ${c.startLesson}–${c.endLesson} 节',
            ],
            onTap: () => onCourse(c),
          ),
        ),
      for (final block in data.exams)
        (
          minute: parseExamClockMinutes(block.exam.startTime)!,
          card: _exam(context, block.exam),
        ),
    ]..sort((a, b) => a.minute.compareTo(b.minute));
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.pageMargin,
        AppSpacing.lg,
        AppSpacing.pageMargin,
        AppSpacing.lg + bottomInset,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          child: Text(
            '${date.month}月${date.day}日  周${scheduleWeekdayLabels[day - 1]}${DateUtils.isSameDay(date, DateTime.now()) ? ' · 今天' : ''}',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        for (final item in items) item.card,
        if (items.isEmpty && data.unscheduledExams.isEmpty && hasCourses)
          const Padding(
            padding: EdgeInsets.symmetric(
              vertical: AppSpacing.xl + AppSpacing.md,
            ),
            child: Center(child: Text('当天没有课程')),
          ),
        for (final section in {
          '当日时间待定': data.unscheduledExams,
          '本学期日期待定': week.undatedExams,
        }.entries)
          if (section.value.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Text(
                section.key,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final e in section.value) _exam(context, e, pending: true),
          ],
      ],
    );
  }

  Widget _exam(BuildContext context, ExamEntry e, {bool pending = false}) =>
      _AgendaCard(
        color: examAmber,
        start: pending ? '待定' : e.startTime,
        end: pending ? '' : e.endTime,
        name: examField(e.courseName),
        lines: [
          e.examName.isEmpty ? '考试' : e.examName,
          examField(formatExamLocation(e, PreferredCampusScope.of(context))),
        ],
        seat: examField(e.seatNumber),
        onTap: () => showScheduleExamDetail(context, e),
      );
}

class _AgendaCard extends StatelessWidget {
  const _AgendaCard({
    required this.color,
    required this.start,
    required this.end,
    required this.name,
    required this.lines,
    required this.onTap,
    this.seat,
  });
  final Color color;
  final String start, end, name;
  final List<String> lines;
  final String? seat;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final s = context.appSurfaces;
    const strong = TextStyle(fontWeight: FontWeight.w700, fontSize: 16);
    final meta = TextStyle(fontSize: 13, color: s.ink2, height: 1.45);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: CampusCard(
        padding: EdgeInsets.zero,
        accentBarColor: color,
        side: seat == null ? BorderSide.none : BorderSide(color: color),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: AppSpacing.lg,
              horizontal: AppSpacing.md,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 62,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(start, style: strong),
                        if (end.isNotEmpty) Text(end, style: meta),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (seat != null) const CampusBadge('考试'),
                      Text(name, style: strong),
                      const SizedBox(height: 4),
                      for (final line in lines)
                        if (line.isNotEmpty) Text(line, style: meta),
                    ],
                  ),
                ),
                if (seat != null)
                  SizedBox(
                    width: 58,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('座号', style: meta),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            seat!,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 30,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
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
