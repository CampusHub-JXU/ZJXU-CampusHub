import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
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
  return buildWeekExamBlocks(
    exams: [entry],
    week: 1,
    weekOneStartDate: DateTime(2026, 3, 2),
  ).single;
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
                  height: block.height,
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
    expect(find.text('14:00-'), findsOneWidget);
    expect(find.text('16:00'), findsOneWidget);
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
                  height: block.height,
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
    expect(find.text('14:00-'), findsOneWidget);
    expect(find.text('16:00'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final examRect = tester.getRect(find.byType(ScheduleExamCell));
    final courseRect = tester.getRect(find.byType(ScheduleCourseCell));
    final fullDayColumnWidth = (360 - 30) / 7;
    expect(examRect.width, lessThan(fullDayColumnWidth));
    expect((examRect.width - courseRect.width).abs(), lessThan(1));
    expect((examRect.left - courseRect.left).abs(), greaterThan(1));
    // 考试 14:00 开始（课程 13:30 开始），块顶按时间轴下移 30 分钟：
    // 30 / 40 节 * 64dp = 48dp。
    expect(examRect.top - courseRect.top, closeTo(48, 0.5));
    expect(examRect.height, closeTo(144, 0.5), reason: '14:00-16:00 共 144dp');
  });

  testWidgets(
    'grid scales rows and exam offsets proportionally with slotHeight',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final block = _block(); // 周三 14:00-16:00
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
          home: Scaffold(
            body: ScheduleGrid(
              weekViewModel: viewModel,
              actualCurrentWeek: 1,
              slotHeight: 88,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      final examRect = tester.getRect(find.byType(ScheduleExamCell));
      final courseRect = tester.getRect(find.byType(ScheduleCourseCell));
      // 30/40 节 * 88dp = 66dp；14:00-16:00 = 2.25 节 * 88 = 198dp。
      expect(examRect.top - courseRect.top, closeTo(66, 0.5));
      expect(examRect.height, closeTo(198, 0.5));
      expect(courseRect.height, closeTo(264, 0.5));

      // 紧凑档 52dp 下同槽并排仍不溢出，考试高度同步等比缩放。
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScheduleGrid(
              weekViewModel: viewModel,
              actualCurrentWeek: 1,
              slotHeight: 52,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byType(ScheduleExamCell)).height,
        closeTo(117, 0.5),
      );
    },
  );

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
    expect(find.text('14:00-'), findsOneWidget);
    expect(find.text('16:00'), findsOneWidget);
    expect(find.text('高等数学'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all six real exams map to their weeks; evening ones visible '
      'after scrolling', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final exams = [
      _examEntry(
        course: '马克思主义基本原理',
        kssj: '第17周 周7(2026-12-27) 10:40-11:40',
        location: '子良楼207（公共计算机实验室五）',
      ),
      _examEntry(
        course: '数据库原理及应用',
        kssj: '第19周 周4(2027-01-07) 18:30-20:30',
        location: '博闻楼(7号楼)报告厅',
      ),
      _examEntry(
        course: '大学物理C2',
        kssj: '第19周 周7(2027-01-10) 18:30-20:30',
        location: '仁心楼(1号楼)546',
      ),
      _examEntry(
        course: '数据结构',
        kssj: '第19周 周7(2027-01-10) 14:00-16:00',
        location: '仁心楼(1号楼)321',
      ),
      _examEntry(
        course: '数字逻辑',
        kssj: '第20周 周3(2027-01-13) 14:00-16:00',
        location: '崇礼楼(10号楼)402',
      ),
      _examEntry(
        course: '线性代数B',
        kssj: '第20周 周3(2027-01-13) 08:30-10:30',
        location: '铭德楼238',
      ),
    ];
    // 与截图课表表头一致的开学日（第 17 周 = 12/21–12/27）。
    final weekOne = DateTime(2026, 8, 31);

    ScheduleWeekViewModel vmFor(int week) {
      final blocks = buildWeekExamBlocks(
        exams: exams,
        week: week,
        weekOneStartDate: weekOne,
      );
      return ScheduleWeekViewModel(
        week: week,
        days: {
          for (var d = 1; d <= 7; d++)
            d: ScheduleDayCourses(
              currentWeekCourses: const [],
              otherWeekCourses: const [],
              exams: blocks.where((b) => b.weekday == d).toList(),
            ),
        },
      );
    }

    final week17 = vmFor(17);
    expect(week17.coursesForDay(7).exams.map((b) => b.exam.courseName), [
      '马克思主义基本原理',
    ]);
    final week19 = vmFor(19);
    expect(week19.coursesForDay(4).exams.map((b) => b.exam.courseName), [
      '数据库原理及应用',
    ]);
    expect(
      week19.coursesForDay(7).exams.map((b) => b.exam.courseName).toSet(),
      {'数据结构', '大学物理C2'},
    );
    final week20 = vmFor(20);
    expect(
      week20.coursesForDay(3).exams.map((b) => b.exam.courseName).toSet(),
      {'线性代数B', '数字逻辑'},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: ScheduleGrid(weekViewModel: week19, actualCurrentWeek: 17),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ScheduleExamCell), findsNWidgets(3));
    expect(find.text('考试'), findsNWidgets(3));
    expect(find.text('18:30-'), findsNWidgets(2));
    expect(find.text('20:30'), findsNWidgets(2));
    expect(tester.takeException(), isNull);

    // 64dp/节 下 13 节共 832dp，超出 360x800 屏幕：底部提示胶囊应出现，
    // 点击后滚到底部，3 场考试（含两场 18:30-20:30 晚场）全部可见。
    expect(find.text('下方还有考试，向下滑动查看'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('schedule-scroll-hint')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('schedule-scroll-hint')), findsNothing);
    final viewport = tester.getRect(find.byType(ScheduleGrid));
    for (final cell in tester.widgetList<ScheduleExamCell>(
      find.byType(ScheduleExamCell),
    )) {
      final rect = tester.getRect(find.byWidget(cell));
      expect(
        rect.top,
        greaterThanOrEqualTo(viewport.top - 0.5),
        reason: '${cell.block.exam.courseName} 应位于视口内',
      );
      expect(
        rect.bottom,
        lessThanOrEqualTo(viewport.bottom + 0.5),
        reason: '${cell.block.exam.courseName} 滚动后应完整可见',
      );
    }
  });

  testWidgets(
    'scroll hint announces exams below the fold and scrolls to them',
    (tester) async {
      tester.view.physicalSize = const Size(360, 560);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final exams = [
        _examEntry(
          course: '数据库原理及应用',
          kssj: '第19周 周4(2027-01-07) 18:30-20:30',
          location: '博闻楼(7号楼)报告厅',
        ),
        _examEntry(
          course: '大学物理C2',
          kssj: '第19周 周7(2027-01-10) 18:30-20:30',
          location: '仁心楼(1号楼)546',
        ),
        _examEntry(
          course: '数据结构',
          kssj: '第19周 周7(2027-01-10) 14:00-16:00',
          location: '仁心楼(1号楼)321',
        ),
      ];
      final blocks = buildWeekExamBlocks(
        exams: exams,
        week: 19,
        weekOneStartDate: DateTime(2026, 8, 31),
      );
      final viewModel = ScheduleWeekViewModel(
        week: 19,
        days: {
          for (var d = 1; d <= 7; d++)
            d: ScheduleDayCourses(
              currentWeekCourses: const [],
              otherWeekCourses: const [],
              exams: blocks.where((b) => b.weekday == d).toList(),
            ),
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScheduleGrid(weekViewModel: viewModel, actualCurrentWeek: 17),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('schedule-scroll-hint')),
        findsOneWidget,
      );
      expect(find.text('下方还有考试，向下滑动查看'), findsOneWidget);

      // 晚场考试在折叠线以下。
      final viewport = tester.getRect(find.byType(ScheduleGrid));
      final dbCell = tester.widget<ScheduleExamCell>(
        find.ancestor(
          of: find.text('数据库原理及应用'),
          matching: find.byType(ScheduleExamCell),
        ),
      );
      expect(
        tester.getRect(find.byWidget(dbCell)).bottom,
        greaterThan(viewport.bottom),
      );

      await tester.tap(find.byKey(const ValueKey('schedule-scroll-hint')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('schedule-scroll-hint')), findsNothing);
      for (final cell in tester.widgetList<ScheduleExamCell>(
        find.byType(ScheduleExamCell),
      )) {
        final rect = tester.getRect(find.byWidget(cell));
        expect(
          rect.bottom,
          lessThanOrEqualTo(viewport.bottom + 0.5),
          reason: '${cell.block.exam.courseName} 点击提示后应完整可见',
        );
      }
    },
  );

  testWidgets(
    'scroll hint only shows for current-week courses below the fold',
    (tester) async {
      tester.view.physicalSize = const Size(360, 560);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const eveningCourse = CourseEntry(
        courseName: '晚间课程',
        teacherName: '王老师',
        weekday: 4,
        startLesson: 11,
        endLesson: 12,
        weekRange: '1-18周',
        classroom: '101',
        campus: '梁林校区',
        typeSymbol: '◆',
      );
      ScheduleWeekViewModel viewModelWith({
        List<CourseEntry> currentWeekCourses = const [],
        List<CourseEntry> otherWeekCourses = const [],
      }) {
        return ScheduleWeekViewModel(
          week: 19,
          days: {
            for (var d = 1; d <= 7; d++)
              d: ScheduleDayCourses(
                currentWeekCourses: d == 4 ? currentWeekCourses : const [],
                otherWeekCourses: d == 4 ? otherWeekCourses : const [],
              ),
          },
        );
      }

      // 只有空行（没有任何本周课程 / 考试）时，即使格子能滚动也不提示。
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScheduleGrid(
              weekViewModel: viewModelWith(),
              actualCurrentWeek: 17,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('schedule-scroll-hint')), findsNothing);

      // 只有非本周课程在下方，也不算「下方有课程」。
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScheduleGrid(
              weekViewModel: viewModelWith(
                otherWeekCourses: const [eveningCourse],
              ),
              actualCurrentWeek: 17,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('schedule-scroll-hint')), findsNothing);

      // 本周课程位于折叠线以下 → 中性文案提示，点击后滚到可见位置并隐藏。
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScheduleGrid(
              weekViewModel: viewModelWith(
                currentWeekCourses: const [eveningCourse],
              ),
              actualCurrentWeek: 17,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('下方有课程，向下滑动查看'), findsOneWidget);
      expect(find.text('下方还有考试，向下滑动查看'), findsNothing);

      final viewport = tester.getRect(find.byType(ScheduleGrid));
      final courseCell = find.byType(ScheduleCourseCell);
      expect(
        tester.getRect(courseCell).bottom,
        greaterThan(viewport.bottom),
        reason: '晚课初始应位于折叠线以下',
      );

      await tester.tap(find.byKey(const ValueKey('schedule-scroll-hint')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('schedule-scroll-hint')), findsNothing);
      expect(
        tester.getRect(courseCell).bottom,
        lessThanOrEqualTo(viewport.bottom + 0.5),
      );
    },
  );

  testWidgets('course cell fills its height so room text is not truncated', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const course = CourseEntry(
      courseName: '大学物理C2',
      teacherName: '陈晨',
      weekday: 1,
      startLesson: 6,
      endLesson: 7,
      weekRange: '1-18周',
      classroom: '崇礼楼(10号楼)501',
      campus: '梁林校区',
      typeSymbol: '◆',
    );
    final viewModel = ScheduleWeekViewModel(
      week: 17,
      days: {
        1: const ScheduleDayCourses(
          currentWeekCourses: [course],
          otherWeekCourses: [],
        ),
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScheduleGrid(weekViewModel: viewModel, actualCurrentWeek: 17),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final titleFinder = find.text('大学物理C2');
    final roomFinder = find.text('崇礼楼(10号楼)501');
    final teacherFinder = find.text('陈晨');
    expect(
      tester.renderObject<RenderParagraph>(titleFinder).didExceedMaxLines,
      isFalse,
    );
    expect(
      tester.renderObject<RenderParagraph>(roomFinder).didExceedMaxLines,
      isFalse,
    );
    expect(
      tester.renderObject<RenderParagraph>(teacherFinder).didExceedMaxLines,
      isFalse,
    );

    final cellRect = tester.getRect(find.byType(ScheduleCourseCell));
    final titleRect = tester.getRect(titleFinder);
    final roomRect = tester.getRect(roomFinder);
    final teacherRect = tester.getRect(teacherFinder);
    // 课名保持左上角。
    expect(titleRect.left - cellRect.left, lessThan(12));
    expect(titleRect.top - cellRect.top, lessThan(12));
    // 教室 / 教师在右下角，最后一个字正好贴着卡片右下角（只留 2dp 外边距
    // + 3dp 内边距），没有额外空白留在最下面。
    expect(cellRect.right - roomRect.right, lessThanOrEqualTo(8));
    expect(cellRect.right - teacherRect.right, lessThanOrEqualTo(8));
    expect(cellRect.bottom - teacherRect.bottom, lessThanOrEqualTo(8));
    expect(roomRect.bottom, lessThanOrEqualTo(teacherRect.top + 0.5));
    // 空位留在课名与教室之间，而不是为了撑满高度把文字整体上移。
    expect(roomRect.top - titleRect.bottom, greaterThan(10));
  });

  testWidgets('one-hour exam cell shows full title, time and room line', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final exam = _examEntry(
      course: '马克思基本原理',
      kssj: '第17周 周7(2026-12-27) 10:40-11:40',
      location: '子良楼207（公共计算机实验室五）',
    );
    final blocks = buildWeekExamBlocks(
      exams: [exam],
      week: 17,
      weekOneStartDate: DateTime(2026, 8, 31),
    );
    final viewModel = ScheduleWeekViewModel(
      week: 17,
      days: {
        7: ScheduleDayCourses(
          currentWeekCourses: const [],
          otherWeekCourses: const [],
          exams: blocks,
        ),
      },
    );
    await tester.pumpWidget(
      PreferredCampusScope(
        campus: PreferredCampus.lianglin,
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleGrid(weekViewModel: viewModel, actualCurrentWeek: 17),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final titleFinder = find.text('马克思基本原理');
    final timeStartFinder = find.text('10:40-');
    final timeEndFinder = find.text('11:40');
    final roomFinder = find.text('子良楼207（公共计算机实验室五）');
    expect(titleFinder, findsOneWidget);
    expect(timeStartFinder, findsOneWidget);
    expect(timeEndFinder, findsOneWidget);
    expect(roomFinder, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(titleFinder).didExceedMaxLines,
      isFalse,
      reason: '1 小时考试也要完整显示课名',
    );
    expect(
      tester.renderObject<RenderParagraph>(timeStartFinder).didExceedMaxLines,
      isFalse,
      reason: '时间开始部分完整显示',
    );
    expect(
      tester.renderObject<RenderParagraph>(timeEndFinder).didExceedMaxLines,
      isFalse,
      reason: '时间结束部分完整显示',
    );
    final cellRect = tester.getRect(find.byType(ScheduleExamCell));
    final titleRect = tester.getRect(titleFinder);
    final timeStartRect = tester.getRect(timeStartFinder);
    final timeEndRect = tester.getRect(timeEndFinder);
    final roomRect = tester.getRect(roomFinder);
    // 与课程格一致：考试名称在左上角。
    expect(titleRect.left - cellRect.left, lessThan(12));
    expect(titleRect.top - cellRect.top, lessThan(24));
    // 时间与考场整体贴右下角，最后一行正好落在卡片右下角。
    expect(cellRect.right - timeStartRect.right, lessThanOrEqualTo(8));
    expect(cellRect.right - timeEndRect.right, lessThanOrEqualTo(8));
    expect(cellRect.right - roomRect.right, lessThanOrEqualTo(8));
    expect(cellRect.bottom - roomRect.bottom, lessThanOrEqualTo(8));
    expect(timeStartRect.top, greaterThanOrEqualTo(titleRect.bottom - 0.5));
    expect(timeEndRect.top, greaterThanOrEqualTo(timeStartRect.bottom - 0.5));
    expect(roomRect.top, greaterThanOrEqualTo(timeEndRect.bottom - 0.5));
    expect(roomRect.bottom, lessThanOrEqualTo(cellRect.bottom + 0.5));
  });
}
