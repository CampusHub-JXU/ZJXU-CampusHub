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

  /// 返回覆盖该节的全部条目，含从更早节次开始的跨节课程和考试。
  ({
    List<CourseEntry> courses,
    List<CourseEntry> otherWeekCourses,
    List<ScheduleExamBlock> exams,
  })
  entriesForSlot(int lesson) {
    bool covers(CourseEntry c) =>
        c.startLesson <= lesson && lesson <= c.endLesson;
    return (
      courses: currentWeekCourses.where(covers).toList(),
      otherWeekCourses: otherWeekCourses.where(covers).toList(),
      exams: [
        for (final e in exams)
          if (e.startLesson <= lesson && lesson <= e.endLesson) e,
      ],
    );
  }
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
