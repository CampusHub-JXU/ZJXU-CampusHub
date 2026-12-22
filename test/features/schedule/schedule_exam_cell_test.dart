import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/academic/exam_model.dart';
import 'package:jxu_campus_hub/core/academic/exam_schedule_block.dart';
import 'package:jxu_campus_hub/core/academic/schedule_cache_snapshot.dart';
import 'package:jxu_campus_hub/core/academic/schedule_model.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/preferences/preferred_campus.dart';
import 'package:jxu_campus_hub/core/semester/schedule_term_context.dart';
import 'package:jxu_campus_hub/core/semester/semester_calendar.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_page.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_service.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_week_view_model.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_course_cell.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_exam_cell.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_grid.dart';
import 'package:jxu_campus_hub/shared/widgets/preferred_campus_scope.dart';

import '../../helpers/test_setup.dart';

ExamEntry _examEntry({
  String course = '高等数学',
  String kssj = '第1周 周三(2026-03-04) 14:00-16:00',
  String location = '教学楼A301',
  String campus = '梁林校区',
}) {
  return ExamEntry.fromJson({
    'kcmc': course,
    'kch': 'MATH101',
    'kssj': kssj,
    'cdmc': location,
    'cdxqmc': campus,
    'zwh': '15',
    'ksmc': '期末考试',
    'kkxy': '理学院',
    'cxbj': '',
    'xnmc': '2025-2026',
    'xqmmc': '第二学期',
  });
}

ScheduleExamBlock _block({ExamEntry? exam}) {
  final entry = exam ?? _examEntry();
  final span = examLessonSpan(entry.startTime, entry.endTime)!;
  return ScheduleExamBlock(
    exam: entry,
    weekday: 3,
    startLesson: span.startLesson,
    endLesson: span.endLesson,
  );
}

String _dateText(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await resetTestEnvironment();
  });

  testWidgets('exam cell shows exam badge, explicit time and room', (
    tester,
  ) async {
    final block = _block();
    await tester.pumpWidget(
      PreferredCampusScope(
        campus: PreferredCampus.lianglin,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 60,
                height: 300,
                child: ScheduleExamCell(
                  block: block,
                  span: block.span,
                  dayColumnWidth: 60,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('schedule-exam-badge')), findsOneWidget);
    expect(find.text('考试'), findsOneWidget);
    expect(find.text('高等数学'), findsOneWidget);
    expect(find.text('14:00-16:00'), findsOneWidget);
    expect(find.text('教学楼A301'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping an exam cell opens the exam detail sheet', (
    tester,
  ) async {
    final block = _block();
    await tester.pumpWidget(
      PreferredCampusScope(
        campus: PreferredCampus.lianglin,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 60,
                height: 300,
                child: ScheduleExamCell(
                  block: block,
                  span: block.span,
                  dayColumnWidth: 60,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(ScheduleExamCell));
    await tester.pumpAndSettle();

    expect(find.text('考试时间：14:00-16:00'), findsOneWidget);
    expect(find.text('考场：教学楼A301'), findsOneWidget);
    expect(find.text('日期：3月4日 周三'), findsOneWidget);
    expect(find.text('座号：15'), findsOneWidget);
    expect(find.text('期末考试'), findsOneWidget);
    // 考试详情不是课程详情，不出现课程的「教师 / 教室」字段。
    expect(find.textContaining('教师：'), findsNothing);
    expect(find.textContaining('教室：'), findsNothing);
  });

  testWidgets('exam and overlapping course share the slot side by side', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final block = _block();
    const course = CourseEntry(
      courseName: '普通课程',
      teacherName: '李老师',
      weekday: 3,
      startLesson: 6,
      endLesson: 8,
      weekRange: '1-18周',
      classroom: '101',
      campus: '梁林校区',
      typeSymbol: '◆',
    );
    final viewModel = ScheduleWeekViewModel(
      week: 1,
      days: {
        3: ScheduleDayCourses(
          currentWeekCourses: const [course],
          otherWeekCourses: const [],
          exams: [block],
        ),
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: Scaffold(
            body: ScheduleGrid(weekViewModel: viewModel, actualCurrentWeek: 1),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ScheduleExamCell), findsOneWidget);
    expect(find.byType(ScheduleCourseCell), findsOneWidget);
    expect(find.text('考试'), findsOneWidget);
    expect(find.text('普通课程'), findsOneWidget);
    expect(find.text('14:00-16:00'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final examRect = tester.getRect(find.byType(ScheduleExamCell));
    final courseRect = tester.getRect(find.byType(ScheduleCourseCell));
    final fullDayColumnWidth = (360 - 30) / 7;
    expect(examRect.width, lessThan(fullDayColumnWidth));
    expect((examRect.width - courseRect.width).abs(), lessThan(1));
    expect((examRect.left - courseRect.left).abs(), greaterThan(1));
  });

  testWidgets('schedule page overlays exam block in the current week', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final today = DateTime.now();
    SemesterCalendar.instance.semesterStartDate.value = DateTime(
      today.year,
      today.month,
      today.day,
    );
    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: '2025000001',
    );
    ScheduleService.instance.debugSetSnapshot(
      ScheduleCacheSnapshot(
        studentId: '2025000001',
        termContext: termContext,
        courses: const [
          CourseEntry(
            courseName: '高等数学',
            teacherName: '张老师',
            weekday: 1,
            startLesson: 1,
            endLesson: 2,
            weekRange: '1-18周',
            classroom: '101',
            campus: '梁林校区',
            typeSymbol: '◆',
          ),
        ],
        scheduleUpdatedAt: today,
        changeRulesUpdatedAt: today,
      ),
    );
    final wednesday = SemesterCalendar.instance.weekOneStartDate.add(
      const Duration(days: 2),
    );
    final exam = _examEntry(
      kssj: '第1周 周三(${_dateText(wednesday)}) 14:00-16:00',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: SchedulePage(examEntriesProvider: () => [exam]),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(ScheduleExamCell), findsOneWidget);
    expect(find.text('考试'), findsOneWidget);
    expect(find.text('14:00-16:00'), findsOneWidget);
    expect(find.text('高等数学'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
