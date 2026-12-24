import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/academic/exam_model.dart';
import 'package:jxu_campus_hub/core/academic/schedule_cache_snapshot.dart';
import 'package:jxu_campus_hub/core/academic/schedule_model.dart';
import 'package:jxu_campus_hub/core/semester/schedule_term_context.dart';
import 'package:jxu_campus_hub/core/semester/semester_calendar.dart';
import 'package:jxu_campus_hub/core/system_surface/domain_event_bus.dart';
import 'package:jxu_campus_hub/features/schedule/controllers/schedule_page_controller.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_service.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_week_view_model.dart';

import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await resetTestEnvironment();
    final start = SemesterCalendar.instance.semesterStartDate;
    final previous = start.value;
    addTearDown(() => start.value = previous);
    SemesterCalendar.instance.semesterStartDate.value = DateTime(2026, 3, 2);
  });

  ExamEntry exam(String name, [String time = '(2026-03-02) 09:00-10:00']) =>
      ExamEntry.fromJson({'kcmc': name, 'kssj': time});
  CourseEntry course(
    String teacher, {
    int start = 1,
    String id = '',
    String weeks = '1周',
  }) => CourseEntry(
    courseName: '数学',
    teacherName: teacher,
    weekday: 1,
    startLesson: start,
    endLesson: 2,
    classroom: '101',
    campus: '梁林',
    typeSymbol: '',
    weekRange: weeks,
    customId: id,
  );

  SchedulePageController create({
    ScheduleExamEntriesProvider? provider,
    ScheduleExamRefresher? refresh,
    List<CourseEntry> courses = const [],
    ScheduleTermContext? effective,
  }) {
    final c = SchedulePageController(
      loggedIn: true,
      studentId: 'A',
      examEntriesProvider: provider,
      examRefresher: refresh,
      loader: ({termContext, studentId, forceRefresh = false}) async =>
          ScheduleLoadResult(
            effectiveTermContext: effective,
            snapshot: ScheduleCacheSnapshot(
              studentId: studentId!,
              termContext:
                  effective ?? termContext ?? ScheduleTermContext.current(),
              courses: courses,
            ),
          ),
    );
    addTearDown(c.dispose);
    return c;
  }

  test('同名不同教师、跨节、自定义课和两场同时考试全部保留', () async {
    final c = create(
      courses: [
        course('甲'),
        course('乙', start: 2),
        course('甲', id: '1'),
        course('甲', id: '2'),
        course('丙', weeks: '2周'),
      ],
      provider: (_) => [
        exam('A'),
        exam('B'),
        exam('C', '待定'),
        exam('D', '(2026-03-02) 待定'),
      ],
    );
    await c.fetchSchedule();
    final week = c.weekViewModelFor(1);
    final day = week.coursesForDay(1);
    expect(
      day.currentWeekCourses.map(
        (e) => (e.teacherName, e.customId, e.startLesson, e.endLesson),
      ),
      unorderedEquals([
        ('甲', '', 1, 2),
        ('乙', '', 2, 2),
        ('甲', '1', 1, 2),
        ('甲', '2', 1, 2),
      ]),
    );
    expect(day.otherWeekCourses.single.teacherName, '丙');
    expect(
      day.exams.map((e) => e.exam.courseName),
      unorderedEquals(['A', 'B']),
    );
    expect(day.exams.map((e) => e.startLesson), everyElement(2));
    expect(week.undatedExams.single.courseName, 'C');
    expect(day.unscheduledExams.single.courseName, 'D');
    expect(c.weekViewModelFor(2).unscheduledExams, isEmpty);
    await c.setAxisHeight(64);
    expect(c.weekViewModelFor(1).coursesForDay(1).exams.first.topOffset, 88);
  });

  test('切视图保留星期，重新进入时恢复本周周表', () {
    final c = create();
    c.setSelectedWeekday(6);
    c.setDisplayWeek(3);
    c.setViewMode(ScheduleViewMode.agenda);
    expect(c.selectedWeekday, 6);
    c.setViewMode(ScheduleViewMode.week);
    expect(c.selectedWeekday, 6);
    final next = create();
    expect(next.viewMode, ScheduleViewMode.week);
    expect(next.displayWeek, next.currentWeek);
    expect(next.selectedWeekday, DateTime.now().weekday);
  });

  test('偏好交错写盘和迟到读取互不取消', () async {
    final c = create();
    await Future.wait([
      c.setShowNonCurrentWeekCourses(false),
      c.setAxisHeight(80),
    ]);
    final next = create();
    await next.loadDisplayPreferences();
    expect(next.showNonCurrentWeekCourses, isFalse);
    expect(next.axisHeight, 80);
    final third = create();
    await Future.wait([
      third.loadDisplayPreferences(),
      third.setAxisHeight(60),
      third.setAxisHeight(72),
    ]);
    expect(third.showNonCurrentWeekCourses, isFalse);
    expect(third.axisHeight, 72);
    await Future.wait([
      third.setAxisHeight(76),
      third.setShowNonCurrentWeekCourses(true),
    ]);
    await c.loadDisplayPreferences();
    expect(c.axisHeight, 76);
    expect(c.showNonCurrentWeekCourses, isTrue);
  });

  test('只响应考试域，切学期、换号、登出后旧考试不可见', () async {
    var name = '旧';
    final c = create(provider: (owner) => [exam('$owner$name')]);
    List<String> names() => c
        .weekViewModelFor(1)
        .coursesForDay(1)
        .exams
        .map((e) => e.exam.courseName)
        .toList();
    expect(names(), ['A旧']);
    name = '新';
    DomainEventBus.instance.publish(CampusDomain.grades);
    expect(names(), ['A旧']);
    DomainEventBus.instance.publish(CampusDomain.exam);
    expect(names(), ['A新']);
    final term = c.term;
    c.switchTerm(term == 3 ? 12 : 3);
    expect(names(), isEmpty);
    c.switchTerm(term);
    expect(names(), ['A新']);
    c.updateLoggedIn(true, studentId: 'B');
    expect(names(), ['B新']);
    c.updateLoggedIn(false);
    DomainEventBus.instance.publish(CampusDomain.exam);
    expect(names(), isEmpty);
  });

  test('自动回退到另一个学年时清除预热的考试', () async {
    final term = ScheduleTermContext.current();
    final c = create(
      provider: (_) => [exam('A')],
      effective: term.copyWith(academicYear: term.academicYear - 1),
    );
    expect(c.weekViewModelFor(1).coursesForDay(1).exams, isNotEmpty);
    await c.fetchSchedule();
    expect(c.weekViewModelFor(1).coursesForDay(1).exams, isEmpty);
  });

  test('普通加载只读本地，强刷迟到不影响新账号，被动过期保留课程', () async {
    final pending = Completer<void>();
    final requests = <String>[];
    final c = create(
      courses: [course('甲')],
      provider: (owner) => [exam(owner)],
      refresh: (owner) {
        requests.add(owner);
        return pending.future;
      },
    );
    await c.fetchSchedule();
    expect(requests, isEmpty);
    await c.fetchSchedule(forceRefresh: true);
    expect(requests, ['A']);
    c.updateLoggedIn(true, studentId: 'B');
    await c.fetchSchedule();
    final before = c.weekViewModelFor(1);
    pending.complete();
    await pending.future;
    expect(c.weekViewModelFor(1), same(before));
    expect(before.coursesForDay(1).exams.single.exam.courseName, 'B');
    c.markSessionExpiredRetainingCache();
    final day = c.weekViewModelFor(1).coursesForDay(1);
    expect(day.currentWeekCourses, hasLength(1));
    expect(day.exams, isEmpty);
    c.updateLoggedIn(false);
    expect(c.courses, isEmpty);
  });
}
