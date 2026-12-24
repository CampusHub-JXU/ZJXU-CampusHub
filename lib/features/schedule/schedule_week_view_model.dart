import '../../core/academic/exam_model.dart';
import '../../core/academic/exam_schedule_block.dart';
import '../../core/academic/schedule_model.dart';

enum ScheduleViewMode { week, agenda }

class ScheduleDayCourses {
  const ScheduleDayCourses({
    required this.currentWeekCourses,
    required this.otherWeekCourses,
    this.exams = const [],
    this.unscheduledExams = const [],
  });

  final List<CourseEntry> currentWeekCourses;
  final List<CourseEntry> otherWeekCourses;
  final List<ScheduleExamBlock> exams;
  final List<ExamEntry> unscheduledExams;
}

class ScheduleWeekViewModel {
  const ScheduleWeekViewModel({
    required this.week,
    required this.days,
    this.undatedExams = const [],
    this.unscheduledExams = const [],
  });

  final int week;
  final Map<int, ScheduleDayCourses> days;
  final List<ExamEntry> undatedExams;
  final List<ExamEntry> unscheduledExams;

  ScheduleDayCourses coursesForDay(int day) {
    return days[day] ??
        const ScheduleDayCourses(currentWeekCourses: [], otherWeekCourses: []);
  }
}
