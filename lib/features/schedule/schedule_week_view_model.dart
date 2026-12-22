import '../../core/academic/exam_schedule_block.dart';
import '../../core/academic/schedule_model.dart';

class ScheduleDayCourses {
  const ScheduleDayCourses({
    required this.currentWeekCourses,
    required this.otherWeekCourses,
    this.exams = const [],
  });

  final List<CourseEntry> currentWeekCourses;
  final List<CourseEntry> otherWeekCourses;

  /// 该教学周、该星期里按真实考试日期/时间映射出来的考试块。
  ///
  /// 与课程分开保存：不参与课程合并、去重、调课规则与特定日期编辑。
  final List<ScheduleExamBlock> exams;
}

class ScheduleWeekViewModel {
  const ScheduleWeekViewModel({required this.week, required this.days});

  final int week;
  final Map<int, ScheduleDayCourses> days;

  ScheduleDayCourses coursesForDay(int day) {
    return days[day] ??
        const ScheduleDayCourses(currentWeekCourses: [], otherWeekCourses: []);
  }
}
