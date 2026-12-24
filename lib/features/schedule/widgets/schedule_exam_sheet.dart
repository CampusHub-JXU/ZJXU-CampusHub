import 'package:material_ui/material_ui.dart';

import '../../../core/academic/exam_model.dart';
import '../../../core/academic/exam_schedule_block.dart';
import '../../../shared/widgets/app_feedback.dart';
import '../schedule_week_view_model.dart';
import 'schedule_glass.dart';

const examAmber = Color(0xffed9416);
String examField(String text) => text.trim().isEmpty ? '--' : text.trim();

String _when(ExamEntry e) {
  final d = e.examDate;
  final date = d == null ? '日期待定' : '${d.year}年${d.month}月${d.day}日';
  final valid = examAxisRangeForTime(e.startTime, e.endTime) != null;
  return '$date  ${valid ? '${e.startTime}–${e.endTime}' : '时间待定'}';
}

void showScheduleExamDetail(BuildContext context, ExamEntry exam) {
  final fields = {
    '时间': _when(exam),
    if (exam.examTimeRaw.isNotEmpty &&
        (!exam.hasDate ||
            examAxisRangeForTime(exam.startTime, exam.endTime) == null))
      '教务原文': exam.examTimeRaw,
    '校区': exam.campus,
    '考场': exam.location,
    '座位号': exam.seatNumber,
    '课程代码': exam.courseCode,
    if (exam.examName.isNotEmpty) '考试名称': exam.examName,
    if (exam.department.isNotEmpty) '开课部门': exam.department,
    if (exam.isRetake) '重修': '是',
  };
  AppFeedback.sheet<void>(
    context,
    scrollControlled: true,
    builder: (context) => _SheetBody(
      children: [
        Text('考试详情', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Text(
          examField(exam.courseName),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 12),
        for (final field in fields.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 88,
                  child: Text(
                    field.key,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    examField(field.value),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .75,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    ),
  );
}

class ScheduleExamSummary extends StatelessWidget {
  const ScheduleExamSummary({super.key, required this.week});
  final ScheduleWeekViewModel week;
  @override
  Widget build(BuildContext context) {
    final scheduled = [
      for (var d = 1; d <= 7; d++)
        for (final block in week.coursesForDay(d).exams) block.exam,
    ];
    final pending = [...week.unscheduledExams, ...week.undatedExams];
    if (scheduled.isEmpty && pending.isEmpty) return const SizedBox.shrink();
    void open() {
      AppFeedback.sheet<void>(
        context,
        scrollControlled: true,
        builder: (ctx) => _SheetBody(
          children: [
            for (final section in {
              '第 ${week.week} 周考试': scheduled,
              '待定考试': pending,
            }.entries)
              if (section.value.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    section.key,
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
                for (final e in section.value)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(examField(e.courseName)),
                    subtitle: Text(_when(e)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showScheduleExamDetail(ctx, e),
                  ),
              ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      child: ScheduleGlass(
        pill: true,
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    '本周 ${scheduled.length} 场考试${pending.isEmpty ? '' : ' · ${pending.length} 场待定'}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.keyboard_arrow_up, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ScheduleExamCell extends StatelessWidget {
  const ScheduleExamCell({super.key, required this.exam});
  final ExamEntry exam;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xffffce77) : const Color(0xff854600);
    return Semantics(
      button: true,
      label: '考试 ${exam.courseName} ${_when(exam)}',
      excludeSemantics: true,
      onTap: () => showScheduleExamDetail(context, exam),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Material(
          color: examAmber.withValues(alpha: dark ? .20 : .16),
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => showScheduleExamDetail(context, exam),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 1,
                  bottom: 1,
                  width: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: examAmber,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Positioned.fill(
                  left: 4,
                  right: 1,
                  top: 2,
                  bottom: 2,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final w = box.maxWidth.clamp(28.0, 80.0);
                      final lines = ((box.maxHeight - 40) / 12).floor().clamp(
                        1,
                        7,
                      );
                      return FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topLeft,
                        child: SizedBox(
                          width: w,
                          child: DefaultTextStyle(
                            style: TextStyle(
                              color: ink,
                              fontSize: 10.5,
                              height: 1.12,
                              fontWeight: FontWeight.w600,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    color: examAmber,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    '考',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                                for (final t in [exam.startTime, exam.endTime])
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(t),
                                  ),
                                Text(
                                  examField(exam.courseName),
                                  maxLines: lines,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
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
