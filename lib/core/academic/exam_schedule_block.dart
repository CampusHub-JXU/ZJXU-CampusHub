import '../preferences/preferred_campus.dart';
import 'exam_model.dart';
import 'schedule_constants.dart';

/// 考试块在时间轴上至少保留的高度，避免课间空档里的考试压成 0 高度而看不见。
const double scheduleExamMinBlockHeight = 44;

/// 课表网格里的一场考试（由 [ExamEntry] 按真实日期/时间映射到教学周与节次）。
///
/// 考试与普通课程分属两套数据：它不参与课程合并、去重、调课通知与特定日期
/// 编辑，只作为课表周视图里的独立叠加块展示。
///
/// 与「吸附到整节课」不同，考试块的纵向位置按连续时间轴等比计算：
/// [topOffset]/[height] 直接从考试的开始/结束时刻换算成网格像素，
/// [startLesson]/[endLesson] 只是它近似覆盖的节次（供列分配/避让使用）。
class ScheduleExamBlock {
  const ScheduleExamBlock({
    required this.exam,
    required this.weekday,
    required this.startLesson,
    required this.endLesson,
    required this.topOffset,
    required this.height,
  });

  final ExamEntry exam;

  /// 1=周一 … 7=周日（取自 [ExamEntry.examDate] 的真实星期）。
  final int weekday;

  /// 近似覆盖的课表节次范围（1..[scheduleSlotCount]），用于同槽列分配。
  final int startLesson;
  final int endLesson;

  /// 相对课表网格顶部（第 1 节顶部）的逻辑像素位置与高度。
  final double topOffset;
  final double height;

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

/// 把一天中的时刻（分钟）映射到课表纵轴的逻辑像素位置。
///
/// 坐标轴自上而下：每一节课的 [开始, 结束] 时刻线性对应其 68dp 行高
/// （`scheduleGridSlotHeight`）；课间空档折叠为相邻两行的分界点；早于首节
/// 返回 0，晚于末节返回网格总高。这样考试时间与上下课时间不一致时，块会
/// 按真实时间在行内等比偏移，而不是整行吸附。
double examAxisOffsetForMinutes(int minutes) {
  final slotHeight = scheduleGridSlotHeight;
  final totalHeight = scheduleSlotCount * slotHeight;
  final firstStart = parseExamClockMinutes(scheduleSlotTimes.first[0])!;
  if (minutes <= firstStart) return 0;

  for (var i = 0; i < scheduleSlotCount; i++) {
    final slotStart = parseExamClockMinutes(scheduleSlotTimes[i][0])!;
    final slotEnd = parseExamClockMinutes(scheduleSlotTimes[i][1])!;
    if (minutes <= slotEnd) {
      if (minutes <= slotStart) {
        // 处于上一节结束到本节开始之间的课间：落在本节顶部（上节底部）。
        return i * slotHeight;
      }
      final ratio = (minutes - slotStart) / (slotEnd - slotStart);
      return (i + ratio) * slotHeight;
    }
    if (i + 1 < scheduleSlotCount) {
      final nextStart = parseExamClockMinutes(scheduleSlotTimes[i + 1][0])!;
      if (minutes < nextStart) {
        // 课间空档折叠到下一行顶部。
        return (i + 1) * slotHeight;
      }
    }
  }
  return totalHeight;
}

/// 把考试 [startTime]–[endTime] 映射到网格像素范围（top, bottom）。
///
/// 时间缺失 / 倒挂 / 非法返回 null。返回值不做最小高度修正，由调用方决定。
({double top, double bottom})? examAxisRangeForTime(
  String startTime,
  String endTime,
) {
  final examStart = parseExamClockMinutes(startTime);
  final examEnd = parseExamClockMinutes(endTime);
  if (examStart == null || examEnd == null || examEnd <= examStart) return null;
  return (
    top: examAxisOffsetForMinutes(examStart),
    bottom: examAxisOffsetForMinutes(examEnd),
  );
}

/// 由像素范围换算近似覆盖的节次区间（1..[scheduleSlotCount]）。
({int startLesson, int endLesson}) _lessonSpanForPixels(
  double top,
  double bottom,
) {
  final total = scheduleSlotCount * scheduleGridSlotHeight;
  final clampedTop = top.clamp(0.0, total);
  final clampedBottom = bottom.clamp(0.0, total);
  if (clampedBottom <= clampedTop) {
    final lesson =
        (clampedTop / scheduleGridSlotHeight).floor().clamp(
          0,
          scheduleSlotCount - 1,
        ) +
        1;
    return (startLesson: lesson, endLesson: lesson);
  }
  final start =
      (clampedTop / scheduleGridSlotHeight).floor().clamp(
        0,
        scheduleSlotCount - 1,
      ) +
      1;
  final end = (clampedBottom / scheduleGridSlotHeight).ceil().clamp(
    start,
    scheduleSlotCount,
  );
  return (startLesson: start, endLesson: end);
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
  final range = examAxisRangeForTime(startTime, endTime);
  if (range == null) return null;
  return _lessonSpanForPixels(range.top, range.bottom);
}

/// 纯函数：把考试列表映射为指定教学周 [week] 的课表考试块。
///
/// - 没有可解析日期的考试不进入网格（仍保留在考试页「时间待定」）。
/// - 教学周与星期一律按 [examDate] 与 [weekOneStartDate] 推算，和课表表头
///   日期列保持同一坐标系；教务原文的 `第N周` 不再作为定位依据（两者若因
///   开学日设置或教务口径不一致，会让考试出现在错误的周而看起来「消失」）。
/// - 时间跨度非法（缺失 / 倒挂）的考试跳过。
/// - 块位置按连续时间轴等比计算；空档/越界时用最小高度或贴边兜底，保证
///   每场可定位的考试都有可见的块。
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
  final totalHeight = scheduleSlotCount * scheduleGridSlotHeight;
  final blocks = <ScheduleExamBlock>[];
  for (final exam in exams) {
    final date = exam.examDate;
    if (date == null) continue;
    final examDay = DateTime(date.year, date.month, date.day);
    final diffDays = examDay.difference(weekOne).inDays;
    if (diffDays < 0) continue;
    final examWeek = diffDays ~/ 7 + 1;
    if (examWeek != week || examWeek > scheduleWeekCount) continue;
    final range = examAxisRangeForTime(exam.startTime, exam.endTime);
    if (range == null) continue;

    var top = range.top;
    var height = range.bottom - range.top;
    if (height < scheduleExamMinBlockHeight) {
      height = scheduleExamMinBlockHeight;
    }
    if (top + height > totalHeight) {
      top = totalHeight - height;
    }
    if (top < 0) {
      top = 0;
      height = totalHeight;
    }
    final lessonSpan = _lessonSpanForPixels(top, top + height);
    blocks.add(
      ScheduleExamBlock(
        exam: exam,
        weekday: examDay.weekday,
        startLesson: lessonSpan.startLesson,
        endLesson: lessonSpan.endLesson,
        topOffset: top,
        height: height,
      ),
    );
  }
  blocks.sort((a, b) {
    final byTop = a.topOffset.compareTo(b.topOffset);
    if (byTop != 0) return byTop;
    final byName = a.exam.courseName.compareTo(b.exam.courseName);
    if (byName != 0) return byName;
    return a.exam.startTime.compareTo(b.exam.startTime);
  });
  return blocks;
}

/// 与考试页一致的地点文案：去掉首选校区前缀，非首选校区保留「教室 校区」。
String formatExamLocation(ExamEntry exam, PreferredCampus preferred) {
  final room = stripPreferredCampusPrefix(exam.location, preferred);
  final campus = exam.campus.trim();
  if (room.isNotEmpty && preferred.matches(campus)) return room;
  return '$room $campus'.trim();
}
