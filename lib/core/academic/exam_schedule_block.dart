import '../preferences/preferred_campus.dart';
import 'exam_model.dart';
import 'schedule_constants.dart';

/// 课表网格里的一场考试（由 [ExamEntry] 按真实日期/时间映射到教学周与节次）。
///
/// 考试与普通课程分属两套数据：它不参与课程合并、去重、调课通知与特定日期
/// 编辑，只作为课表周视图里的独立叠加块展示。
class ScheduleExamBlock {
  const ScheduleExamBlock({
    required this.exam,
    required this.weekday,
    required this.startLesson,
    required this.endLesson,
  });

  final ExamEntry exam;

  /// 1=周一 … 7=周日（取自 [ExamEntry.examDate] 的真实星期）。
  final int weekday;

  /// 覆盖的课表节次范围（1..[scheduleSlotCount]）。
  final int startLesson;
  final int endLesson;

  int get span => endLesson - startLesson + 1;
}

/// 解析 `H:mm` / `HH:mm` 为当天分钟数；非法或空串返回 null。
int? parseExamClockMinutes(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final parts = text.split(':');
  if (parts.length != 2) return null;
  final hour = int.tryParse(parts[0].trim());
  final minute = int.tryParse(parts[1].trim());
  if (hour == null || minute == null) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  return hour * 60 + minute;
}

/// 把考试的 [startTime]–[endTime] 映射到课表节次区间（1..13）。
///
/// 节次时间来自 [scheduleSlotTimes]；采用区间重叠定位（`slotEnd > 开始` 且
/// `slotStart < 结束`），所以考试中途跨过多个课间也能覆盖完整范围。
/// 时间缺失 / 倒挂 / 非法返回 null（宁可不画也不错位）；与所有节次都没有
/// 重叠时（例如午休空档）落到开始时刻之后最近的一节，全部在末节之后则落
/// 最后一节。
({int startLesson, int endLesson})? examLessonSpan(
  String startTime,
  String endTime,
) {
  final examStart = parseExamClockMinutes(startTime);
  final examEnd = parseExamClockMinutes(endTime);
  if (examStart == null || examEnd == null || examEnd <= examStart) return null;

  int? first;
  int? last;
  for (var i = 0; i < scheduleSlotTimes.length; i++) {
    final slotStart = parseExamClockMinutes(scheduleSlotTimes[i][0])!;
    final slotEnd = parseExamClockMinutes(scheduleSlotTimes[i][1])!;
    if (slotEnd > examStart && slotStart < examEnd) {
      first ??= i + 1;
      last = i + 1;
    }
  }
  if (first != null && last != null) {
    return (startLesson: first, endLesson: last);
  }
  for (var i = 0; i < scheduleSlotTimes.length; i++) {
    final slotEnd = parseExamClockMinutes(scheduleSlotTimes[i][1])!;
    if (slotEnd > examStart) {
      return (startLesson: i + 1, endLesson: i + 1);
    }
  }
  return (startLesson: scheduleSlotCount, endLesson: scheduleSlotCount);
}

/// 纯函数：把考试列表映射为指定教学周 [week] 的课表考试块。
///
/// - 没有可解析日期的考试不进入网格（仍保留在考试页「时间待定」）。
/// - 周次优先采用教务原文里的 `第N周`（[ExamEntry.weekNumber]，1..20）；
///   缺省时由 [examDate] 与 [weekOneStartDate] 推算并校验范围。
/// - 星期一律取 [examDate] 的真实 `weekday`：现有解析器对中文「周三」的
///   `weekday` 正则不生效，不能依赖。
/// - 时间跨度非法（缺失 / 倒挂）的考试跳过。
List<ScheduleExamBlock> buildWeekExamBlocks({
  required List<ExamEntry> exams,
  required int week,
  required DateTime weekOneStartDate,
}) {
  if (week < 1 || week > scheduleWeekCount) return const [];
  final weekOne = DateTime(
    weekOneStartDate.year,
    weekOneStartDate.month,
    weekOneStartDate.day,
  );
  final blocks = <ScheduleExamBlock>[];
  for (final exam in exams) {
    final date = exam.examDate;
    if (date == null) continue;
    final examDay = DateTime(date.year, date.month, date.day);
    final examWeek = _examWeekNumber(exam, examDay, weekOne);
    if (examWeek != week) continue;
    final span = examLessonSpan(exam.startTime, exam.endTime);
    if (span == null) continue;
    blocks.add(
      ScheduleExamBlock(
        exam: exam,
        weekday: examDay.weekday,
        startLesson: span.startLesson,
        endLesson: span.endLesson,
      ),
    );
  }
  blocks.sort((a, b) {
    final byLesson = a.startLesson.compareTo(b.startLesson);
    if (byLesson != 0) return byLesson;
    final byName = a.exam.courseName.compareTo(b.exam.courseName);
    if (byName != 0) return byName;
    return a.exam.startTime.compareTo(b.exam.startTime);
  });
  return blocks;
}

int _examWeekNumber(ExamEntry exam, DateTime examDay, DateTime weekOne) {
  if (exam.weekNumber >= 1 && exam.weekNumber <= scheduleWeekCount) {
    return exam.weekNumber;
  }
  final diffDays = examDay.difference(weekOne).inDays;
  if (diffDays < 0) return 0;
  final computed = diffDays ~/ 7 + 1;
  if (computed < 1 || computed > scheduleWeekCount) return 0;
  return computed;
}

/// 与考试页一致的地点文案：去掉首选校区前缀，非首选校区保留「教室 校区」。
String formatExamLocation(ExamEntry exam, PreferredCampus preferred) {
  final room = stripPreferredCampusPrefix(exam.location, preferred);
  final campus = exam.campus.trim();
  if (room.isNotEmpty && preferred.matches(campus)) return room;
  return '$room $campus'.trim();
}
