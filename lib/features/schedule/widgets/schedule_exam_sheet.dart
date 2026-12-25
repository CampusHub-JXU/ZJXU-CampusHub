import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/academic/exam_model.dart';
import '../../../core/academic/exam_schedule_block.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_surface_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/academic_sheet_builder.dart';
import '../../../shared/widgets/preferred_campus_scope.dart';
import '../schedule_week_view_model.dart';

const examAmber = AppColors.warning;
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
  showCampusBottomSheet<void>(
    context,
    builder: academicSheetBuilder(
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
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
      showCampusBottomSheet<void>(
        context,
        builder: academicSheetBuilder(
          (ctx) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final section in {
                '第 ${week.week} 周考试': scheduled,
                '待定考试': pending,
              }.entries)
                if (section.value.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.md,
                    ),
                    child: Text(
                      section.key,
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  for (final e in section.value)
                    CampusListTile(
                      title: examField(e.courseName),
                      subtitle: _when(e),
                      onTap: () => showScheduleExamDetail(ctx, e),
                    ),
                ],
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: AppSpacing.sm,
        horizontal: AppSpacing.lg,
      ),
      child: CampusGlassFloatingPill(
        onPressed: open,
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
    );
  }
}

class ScheduleExamCell extends StatelessWidget {
  const ScheduleExamCell({super.key, required this.exam});
  final ExamEntry exam;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    void open() => showScheduleExamDetail(context, exam);
    return Semantics(
      button: true,
      label: '考试 ${exam.courseName} ${_when(exam)} ${exam.location}',
      excludeSemantics: true,
      onTap: open,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxs - CampusTokens.divider),
        child: CampusCard(
          radius: AppRadius.cell,
          padding: EdgeInsets.zero,
          accentBarColor: examAmber,
          child: InkWell(
            onTap: open,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                CampusTokens.accentWidth + AppSpacing.xxs,
                AppSpacing.xs,
                AppSpacing.xxs,
                AppSpacing.xs,
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  // 同时段并排时列宽可能不足两个汉字，保留一个可缩放的排版宽度。
                  final gap = box.maxHeight < 90
                      ? AppSpacing.xxs
                      : AppSpacing.xs;
                  final width = box.maxWidth.clamp(28.0, double.infinity);
                  return FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints.tightFor(width: width)
                          .copyWith(minHeight: box.maxHeight),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '考试',
                                key: const ValueKey('schedule-exam-badge'),
                                style: AppScheduleType.slotTime.copyWith(
                                  color: context.appSurfaces.warning,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: gap),
                              Text(
                                examField(exam.courseName),
                                style: AppScheduleType.cellTitle.copyWith(
                                  color: colors.onSurface,
                                ),
                                maxLines: box.maxHeight >= 120 ? 4 : 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                          Padding(
                            padding: EdgeInsets.only(top: gap),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  examField(
                                    formatExamLocation(
                                      exam,
                                      PreferredCampusScope.of(context),
                                    ),
                                  ),
                                  textAlign: TextAlign.end,
                                  style: AppScheduleType.cellRoom.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                SizedBox(height: gap),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${exam.startTime}–${exam.endTime}',
                                    style: AppScheduleType.slotTime.copyWith(
                                      color: colors.onSurface,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
