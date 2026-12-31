import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:go_router/go_router.dart';

import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/semester/term_repository.dart';
import 'package:jxu_campus_hub/core/semester/semester_calendar.dart';
import 'package:jxu_campus_hub/core/academic/schedule_cache_snapshot.dart';
import 'package:jxu_campus_hub/core/academic/exam_model.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_exam_sheet.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_course_cell.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_grid.dart';
import 'package:jxu_campus_hub/features/schedule/widgets/schedule_slot_column.dart';
import 'package:jxu_campus_hub/core/academic/schedule_model.dart';
import 'package:jxu_campus_hub/core/storage/app_preferences_store.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_page.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_service.dart';
import 'package:jxu_campus_hub/core/semester/schedule_term_context.dart';

import '../../helpers/mock_http_client_adapter.dart';

import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await resetTestEnvironment();
    final start = SemesterCalendar.instance.semesterStartDate;
    final previous = start.value;
    final checker = ConnectModeResolver.instance.directReachabilityChecker;
    addTearDown(() {
      start.value = previous;
      ConnectModeResolver.instance.directReachabilityChecker = checker;
    });
    ConnectModeResolver.instance.directReachabilityChecker = () async => true;
    final today = DateTime.now();
    SemesterCalendar.instance.semesterStartDate.value = DateTime(
      today.year,
      today.month,
      today.day,
    );
  });

  ScheduleCacheSnapshot cachedSnapshotFor(
    String studentId,
    String courseName,
    ScheduleTermContext termContext,
  ) {
    return ScheduleCacheSnapshot(
      studentId: studentId,
      termContext: termContext,
      courses: [
        CourseEntry(
          courseName: courseName,
          teacherName: '教师',
          weekday: 1,
          startLesson: 1,
          endLesson: 2,
          weekRange: '1-18周',
          classroom: '101',
          campus: '梁林校区',
          typeSymbol: '',
        ),
      ],
      scheduleUpdatedAt: DateTime.now(),
      changeRulesUpdatedAt: DateTime.now(),
    );
  }

  // 页面可能仍在刷新缓存；只推进当前路由或翻页动画。
  Future<void> advance(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
  }

  Future<void> mixedPage(WidgetTester tester) async {
    const id = '2025000001';
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: id);
    final term = ScheduleTermContext.current();
    ScheduleService.instance.debugSetSnapshot(
      ScheduleCacheSnapshot(
        studentId: id,
        termContext: term,
        courses: [
          for (final name in ['甲课程', '乙课程'])
            ...cachedSnapshotFor(id, name, term).courses,
        ],
        scheduleUpdatedAt: DateTime.now(),
        changeRulesUpdatedAt: DateTime.now(),
      ),
    );
    final monday = SemesterCalendar.instance.weekOneStartDate
        .toIso8601String()
        .substring(0, 10);
    await tester.pumpWidget(
      MaterialApp(
        home: SchedulePage(
          examEntriesProvider: (_) => [
            ExamEntry.fromJson({
              'kssj': '($monday) 08:15-09:15',
              'kcmc': '甲考试',
              'kch': 'CODE-1',
              'cdmc': 'A101',
              'cdxqmc': '梁林',
              'zwh': '027',
            }),
            ExamEntry.fromJson({'kssj': '($monday) 待定', 'kcmc': '缺时间考试'}),
            ExamEntry.fromJson({'kssj': '待定', 'kcmc': '缺日期考试'}),
          ],
        ),
      ),
    );
    await advance(tester);
  }

  testWidgets('首屏显示晚课，左侧按上课时间、节次、下课时间排列', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 914));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await mixedPage(tester);
    double y(String text) => tester
        .getCenter(
          find.descendant(
            of: find.byType(ScheduleSlotColumn),
            matching: find.text(text),
          ),
        )
        .dy;
    expect(y('08:00'), lessThan(y('1')));
    expect(y('1'), lessThan(y('08:40')));
    expect(y('19:55'), lessThan(914));
    expect(
      tester.getBottomLeft(find.byType(ScheduleGrid)).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(ScheduleExamSummary)).dy),
    );
    expect(find.textContaining('最近更新'), findsNothing);
  });

  testWidgets('周日切换保留所选星期，滑动跨周并可从选周菜单返回', (tester) async {
    await mixedPage(tester);
    expect(find.byType(ScheduleGrid), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('schedule-day-7')));
    await tester.pump();
    await tester.dragFrom(
      tester.getCenter(find.text('周')),
      const Offset(52, 0),
    );
    await advance(tester);
    expect(find.textContaining('周日'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await advance(tester);
    expect(find.text('第 2 周'), findsOneWidget);
    expect(find.textContaining('周一'), findsOneWidget);
    await tester.tap(find.text('周'));
    await advance(tester);
    await tester.tap(find.text('第 2 周'));
    await advance(tester);
    expect(find.byType(CampusGlassPopoverMenu<int>), findsOneWidget);
    expect(find.text('第2周 ✓'), findsOneWidget);
    await tester.tap(find.text('第1周'));
    await advance(tester);
    await tester.tap(
      find.descendant(
        of: find.bySubtype<CampusGlassSegmentedControl>(),
        matching: find.text('日'),
      ),
    );
    await advance(tester);
    expect(find.text('甲课程'), findsOneWidget);
    expect(find.text('甲考试'), findsOneWidget);
    expect(find.text('027'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('甲课程')).dy,
      lessThan(tester.getTopLeft(find.text('甲考试')).dy),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -420));
    await advance(tester);
    expect(find.text('缺时间考试'), findsOneWidget);
    expect(find.text('缺日期考试'), findsOneWidget);
    await tester.ensureVisible(find.text('甲考试'));
    await advance(tester);
    await tester.tap(find.text('甲考试'));
    await advance(tester);
    expect(find.text('CODE-1'), findsOneWidget);
  });

  testWidgets('左右滑周、回到今天和时间轴调节同步更新考试位置', (tester) async {
    await mixedPage(tester);
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await advance(tester);
    expect(find.text('第 2 周'), findsOneWidget);
    expect(find.text('本周 0 场考试，1 场待定'), findsOneWidget);
    await tester.tap(find.byTooltip('回到今天'));
    await advance(tester);
    expect(find.text('第 1 周'), findsOneWidget);
    await tester.tap(find.byTooltip('更多操作'));
    await advance(tester);
    await tester.tap(find.text('显示设置'));
    await advance(tester);
    await tester.tap(find.text('时间轴高度'));
    await advance(tester);
    await tester.tap(find.byKey(const ValueKey('schedule-axis-preset-76')));
    await advance(tester);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('schedule-axis-value')))
          .data,
      '76 dp',
    );
    expect(tester.getSize(find.byType(ScheduleCourseCell).first).height, 152);
    await tester.tap(find.text('恢复默认'));
    await advance(tester);
    expect(tester.getSize(find.byType(ScheduleCourseCell).first).height, 112);
    await tester.drag(
      find.byKey(const ValueKey('schedule-axis-slider')),
      const Offset(500, 0),
    );
    await advance(tester);
    final course = tester.getRect(find.byType(ScheduleCourseCell).first);
    expect(course.height, 176);
    expect(
      tester.getRect(find.byType(ScheduleExamCell)).top - course.top,
      closeTo(88 * 15 / 40, .01),
    );
  });

  testWidgets('翻到其他周不沿用星期选择高亮，仅本周今天保持实心标记', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 914));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await mixedPage(tester);
    final today = DateTime.now().weekday;
    final otherDay = today == 1 ? 2 : 1;

    Color? circleColor(int week, int day) {
      final dayCell = find.descendant(
        of: find.byKey(ValueKey('week-grid-$week')),
        matching: find.byKey(ValueKey('schedule-day-$day')),
      );
      final circle = find.descendant(
        of: dayCell,
        matching: find.byType(Container),
      );
      final decoration =
          tester.widget<Container>(circle.first).decoration as BoxDecoration?;
      return decoration?.color;
    }

    expect(circleColor(1, today), isNotNull);
    expect(circleColor(1, otherDay), isNull);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('week-grid-1')),
        matching: find.byKey(ValueKey('schedule-day-$otherDay')),
      ),
    );
    await tester.pump();
    final todayColor = circleColor(1, today);
    final selectedColor = circleColor(1, otherDay);
    expect(todayColor, isNotNull);
    expect(selectedColor, isNotNull);
    expect(selectedColor, isNot(todayColor));

    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await advance(tester);
    expect(find.text('第 2 周'), findsOneWidget);
    for (var day = 1; day <= 7; day++) {
      expect(circleColor(2, day), isNull, reason: '第2周星期$day不应沿用星期高亮');
    }
  });

  testWidgets('周视图考试块顶部放科目，底部放考场与时间', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 52,
            height: 132,
            child: ScheduleExamCell(
              exam: ExamEntry.fromJson({
                'kssj': '(2027-01-06) 08:30-10:30',
                'kcmc': '数字经济概论',
                'cdmc': '铭德楼140',
              }),
            ),
          ),
        ),
      ),
    );
    final cell = tester.getRect(find.byType(ScheduleExamCell));
    final title = tester.getRect(find.text('数字经济概论'));
    final room = tester.getRect(find.text('铭德楼140'));
    final time = tester.getRect(find.text('08:30–10:30'));
    expect(tester.getTopLeft(find.text('考试')).dx, closeTo(title.left, 1));
    expect(title.bottom, lessThan(cell.center.dy));
    expect(room.top, greaterThan(cell.center.dy));
    expect(room.bottom, lessThan(time.top));
    expect(time.bottom, inInclusiveRange(cell.bottom - 10, cell.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏冲突课与连续定位考试并排，长按考试不进入编辑，点按显示真实字段', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await mixedPage(tester);
    final cells = find.byType(ScheduleCourseCell);
    final exam = find.byType(ScheduleExamCell);
    expect(cells, findsNWidgets(2));
    expect(exam, findsOneWidget);
    for (final block in [cells.first, exam]) {
      final card = tester.widget<CampusCard>(
        find.descendant(of: block, matching: find.byType(CampusCard)),
      );
      expect(card.radius, 10);
      expect(card.style, CampusCardStyle.plain);
      expect(card.accentBarColor, isNotNull);
      expect(card.side.style, BorderStyle.none);
      if (block == exam) expect(card.accentBarColor, examAmber);
    }
    expect(
      find.descendant(of: exam, matching: find.text('考试')),
      findsOneWidget,
    );
    final a = tester.getRect(cells.first),
        b = tester.getRect(cells.last),
        e = tester.getRect(exam);
    expect(a.overlaps(b) || a.overlaps(e) || b.overlaps(e), isFalse);
    expect(e.top - a.top, closeTo(56 * 15 / 40, .01));
    for (final text in ['08:15–09:15', 'A101 梁林']) {
      expect(
        find.descendant(of: exam, matching: find.text(text)),
        findsOneWidget,
      );
    }
    final gesture = await tester.startGesture(e.center);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('完成'), findsNothing);
    await gesture.moveBy(const Offset(0, 40));
    await gesture.up();
    await advance(tester);
    expect(find.text('考试详情'), findsNothing);
    await tester.tap(exam);
    await advance(tester);
    final sheet = find.byType(CampusBottomSheet);
    for (final field in ['考试详情', 'CODE-1', 'A101', '梁林', '027']) {
      expect(
        find.descendant(of: sheet, matching: find.text(field)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: sheet, matching: find.textContaining('08:15–09:15')),
      findsOneWidget,
    );
  });

  testWidgets('汇总区分本周考试和两类待定，不向周表插入虚构时间', (tester) async {
    await mixedPage(tester);
    expect(find.text('缺日期考试'), findsNothing);
    expect(find.byType(CampusGlassFloatingPill), findsOneWidget);
    await tester.tap(find.text('本周 1 场考试，2 场待定'));
    await advance(tester);
    expect(find.byType(CampusBottomSheet), findsOneWidget);
    expect(find.text('待定考试'), findsOneWidget);
    expect(find.text('缺时间考试'), findsOneWidget);
    await tester.tap(find.text('缺日期考试'));
    await advance(tester);
    expect(find.text('考试详情'), findsOneWidget);
    expect(find.textContaining('日期待定'), findsWidgets);
    expect(find.text('--'), findsWidgets);
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'B');
    await advance(tester);
    expect(find.byType(CampusBottomSheet), findsNothing);
  });

  testWidgets('shows course change reminders above the schedule grid', (
    tester,
  ) async {
    final now = DateTime.now();
    final termContext = ScheduleTermContext.current(now);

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
            courseName: 'AI+创新创业基础',
            teacherName: '胡亚楠',
            weekday: 5,
            startLesson: 8,
            endLesson: 9,
            weekRange: '1-18周',
            classroom: '铭德楼468',
            campus: '梁林校区',
            typeSymbol: '',
          ),
        ],
        changeRules: [
          CourseChangeRule(
            type: CourseChangeType.reschedule,
            originalLesson: CourseLessonSlot(
              week: 5,
              weekday: 4,
              startLesson: 8,
              endLesson: 9,
            ),
            targetLesson: CourseLessonSlot(
              week: 5,
              weekday: 5,
              startLesson: 8,
              endLesson: 9,
            ),
            courseName: 'AI+创新创业基础',
            teacherName: '胡亚楠',
            classroom: '铭德楼468',
            termContext: termContext,
          ),
        ],
        scheduleUpdatedAt: now,
        changeRulesUpdatedAt: now,
        changeRulesCurrentScoped: true,
      ),
    );

    await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    bool hasDot() => tester
        .widget<Badge>(
          find.byKey(
            const ValueKey('schedule-notice-dot'),
            skipOffstage: false,
          ),
        )
        .isLabelVisible;
    expect(hasDot(), isTrue);
    expect(find.byTooltip('调课提醒'), findsOneWidget);
    await tester.tap(find.byTooltip('调课提醒'));
    await advance(tester);
    expect(hasDot(), isTrue);
    expect(find.byKey(const ValueKey('change-unread')), findsOneWidget);
    expect(find.text('调课提醒'), findsOneWidget);
    expect(find.text('AI+创新创业基础'), findsWidgets);
    // 调课为「原 / 改」对照，时段统一「周X a–b 节」。
    expect(find.textContaining('周四 8–9 节'), findsOneWidget);
    expect(find.textContaining('周五 8–9 节 铭德楼468'), findsOneWidget);
    expect(find.textContaining(' -> '), findsNothing);
    expect(find.text('胡亚楠'), findsWidgets);
    await tester.drag(
      find.byKey(const ValueKey('change-unread')),
      const Offset(450, 0),
    );
    await advance(tester);
    await advance(tester);
    expect(find.byKey(const ValueKey('change-unread')), findsNothing);
    await tester.binding.handlePopRoute();
    await advance(tester);
    expect(hasDot(), isFalse);
  });

  testWidgets(
    'top-right bar keeps at most two direct actions with the rest in overflow',
    (tester) async {
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '2025000001',
      );
      ScheduleService.instance.debugSetSnapshot(
        cachedSnapshotFor('2025000001', '顶栏动作收敛', termContext),
      );

      await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 顶栏只保留返回、视图与菜单，刷新由下拉手势触发。
      final directButtons = find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(CampusGlassIconButton),
      );
      expect(directButtons, findsNWidgets(2));
      expect(find.bySubtype<CampusGlassSegmentedControl>(), findsOneWidget);
      expect(find.text('刷新课表'), findsNothing);
      expect(find.byTooltip('更多操作'), findsOneWidget);

      // 溢出菜单承载全部既有功能入口。
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pump();
      expect(find.textContaining('刷新课表'), findsNothing);
      expect(find.textContaining('最近更新'), findsNothing);
      expect(find.text('查看考试安排'), findsOneWidget);
      expect(find.text('时间轴高度'), findsNothing);
      expect(find.text('显示设置'), findsOneWidget);
      expect(find.text('切换学期'), findsOneWidget);
      final surface = find.bySubtype<CampusGlassPopoverMenu>();
      final fullSize = tester.getSize(surface);
      await tester.pump(const Duration(milliseconds: 70));
      expect(tester.getSize(surface), fullSize);
      await tester.pump(const Duration(milliseconds: 70));
      expect(tester.getSize(surface), fullSize);
      expect(find.text('添加自定义课程'), findsOneWidget);
      expect(fullSize.width, 192);
      expect(find.textContaining('第一学期'), findsNothing);
      expect(find.text('显示非本周课程：开'), findsNothing);
      await advance(tester);
      await tester.tap(find.text('切换学期'));
      await advance(tester);
      expect(find.textContaining('第一学期'), findsOneWidget);
      expect(find.textContaining('第二学期'), findsOneWidget);
      expect(find.textContaining('学期 ✓'), findsOneWidget);
      expect(find.text('刷新课表'), findsNothing);
      await tester.binding.handlePopRoute();
      await advance(tester);
      expect(find.text('显示设置'), findsOneWidget);
      await tester.tapAt(const Offset(8, 580));
      await advance(tester);
      expect(surface, findsNothing);
    },
  );

  testWidgets('switching accounts replaces the visible schedule immediately', (
    tester,
  ) async {
    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: '2025000001',
    );
    ScheduleService.instance.debugSetSnapshot(
      cachedSnapshotFor('2025000001', 'A班专属课程', termContext),
    );
    ScheduleService.instance.debugSetSnapshot(
      cachedSnapshotFor('2025000002', 'B班专属课程', termContext),
    );

    await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
    await tester.pump();
    expect(find.text('A班专属课程'), findsWidgets);
    expect(find.text('B班专属课程'), findsNothing);

    // 直接 A → B，不经登出，仍必须清除 A 的详情和底页数据。
    await tester.tap(find.text('A班专属课程').first);
    await advance(tester);
    expect(find.textContaining('教室：101'), findsOneWidget);
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: '2025000002',
    );
    await advance(tester);

    expect(find.text('B班专属课程'), findsWidgets);
    expect(find.text('A班专属课程'), findsNothing);
    expect(find.textContaining('教室：101'), findsNothing);
  });

  testWidgets('switching terms from the menu shows the selected term cache', (
    tester,
  ) async {
    final current = ScheduleTermContext.current();
    final other = current.copyWith(term: current.term == 3 ? 12 : 3);
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: '2025000001',
    );
    ScheduleService.instance.debugSetSnapshot(
      cachedSnapshotFor('2025000001', '本学期专属课程', current),
    );
    ScheduleService.instance.debugSetSnapshot(
      cachedSnapshotFor('2025000001', '另一学期专属课程', other),
    );

    await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
    await tester.pump();
    expect(find.text('本学期专属课程'), findsWidgets);

    // 学期切换已收进 ⋮ 溢出菜单（当前学期带选中标记）。
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('切换学期'));
    await advance(tester);
    await tester.tap(find.text(other.term == 12 ? '第二学期' : '第一学期'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('另一学期专属课程'), findsWidgets);
    expect(find.text('本学期专属课程'), findsNothing);
  });

  Future<void> pumpLoginView(
    WidgetTester tester, {
    required bool automaticLoginPaused,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: buildScheduleLoginView(
            automaticLoginPaused: automaticLoginPaused,
            onAction: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('paused automatic login shows manual-login guidance', (
    tester,
  ) async {
    await pumpLoginView(tester, automaticLoginPaused: true);

    expect(find.text('需要手动登录'), findsOneWidget);
    expect(find.textContaining('自动登录已暂停'), findsOneWidget);
    expect(find.text('登录教务系统'), findsOneWidget);
    expect(find.text('登录后查看课表'), findsNothing);
  });

  testWidgets('not paused keeps the original login guidance', (tester) async {
    await pumpLoginView(tester, automaticLoginPaused: false);

    expect(find.text('登录后查看课表'), findsOneWidget);
    expect(find.textContaining('课表刷新依赖教务系统会话'), findsOneWidget);
    expect(find.text('登录教务系统'), findsOneWidget);
    expect(find.text('需要手动登录'), findsNothing);
  });

  testWidgets('schedule grid fits 360px screen at 1.5x text without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: '2025000001',
    );
    ScheduleService.instance.debugSetSnapshot(
      cachedSnapshotFor('2025000001', '大字号下的课程名称', termContext),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: const SchedulePage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('大字号下的课程名称'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a course cell opens the detail sheet', (tester) async {
    final termContext = ScheduleTermContext.current();
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: '2025000001',
    );
    ScheduleService.instance.debugSetSnapshot(
      cachedSnapshotFor('2025000001', '点选课程详情', termContext),
    );

    await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('点选课程详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('教师：'), findsOneWidget);
    expect(find.textContaining('教室：101'), findsOneWidget);
    expect(find.textContaining('节次：第 1 - 2 节'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'course cell exposes a semantics tap action that opens the sheet',
    (tester) async {
      final handle = tester.ensureSemantics();
      final termContext = ScheduleTermContext.current();
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '2025000001',
      );
      ScheduleService.instance.debugSetSnapshot(
        cachedSnapshotFor('2025000001', '语义点选课程详情', termContext),
      );

      await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final cellNode = find.semantics.byLabel('语义点选课程详情，101');
      expect(cellNode.evaluate(), hasLength(1));
      expect(
        cellNode.evaluate().single.getSemanticsData().hasAction(
          SemanticsAction.tap,
        ),
        isTrue,
      );

      // 语义 tap 必须与真实点击等价，打开同一个课程详情弹层。
      tester.semantics.tap(cellNode);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('教师：'), findsOneWidget);
      expect(find.textContaining('教室：101'), findsOneWidget);
      expect(tester.takeException(), isNull);
      handle.dispose();
    },
  );

  /// 未登录刷新与登录引导必须共用同一个教务登录弹层：用 GoRouter 注册同名
  /// 整页登录探针路由，一旦页面重新 push `academic-system-login` 探针页就会出现。
  ///
  /// 未登录时页内可点的刷新入口只有登录引导按钮（AppBar 刷新 / 错误重试只在
  /// controller 仍持有课表时渲染），它与 `_refreshScheduleOrLogin` 的未登录
  /// 分支调用同一个 `_presentLoginPrompt(force: true)`，因此这条点击路径同样
  /// 覆盖「未登录刷新不得跳整页登录」的约束。
  Future<void> pumpPageWithLoginRouteProbe(
    WidgetTester tester, {
    required void Function() onLoginRoutePushed,
  }) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (context, state) => const SchedulePage()),
        GoRoute(
          path: '/academic-system-login',
          name: 'academic-system-login',
          builder: (context, state) {
            onLoginRoutePushed();
            return const Scaffold(body: Center(child: Text('整页登录路由')));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 弹层表单较高：放大视口，保证「关闭」按钮与页内登录按钮都可见可点。
  void useTallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// 所有请求立即失败的 Dio 适配器：用于证明页面是否真的发起了刷新请求，
  /// 同时不触真实网络（请求失败由服务层按既有离线链路处理）。
  Future<MockHttpClientAdapter> installOfflineRequestAdapter() async {
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async =>
        'jxuc_schedule_page_test/$folderName/';
    await DioClient.instance.ensureInitialized();
    final adapter = MockHttpClientAdapter();
    DioClient.instance.dio.httpClientAdapter = adapter;
    return adapter;
  }

  testWidgets('课表顶部轻拉不刷新，拉过阈值松手后强制刷新', (tester) async {
    await TermRepository.instance.debugReset();
    final adapter = await installOfflineRequestAdapter();
    await mixedPage(tester);
    Future<void> settleRequests() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settleRequests();
    int requests() =>
        adapter.requestLog.where((e) => e.contains('xskbcx_cxXsKb')).length;
    final before = requests();
    final grid = find.byType(ScheduleGrid);
    await tester.drag(grid, const Offset(0, 36));
    await settleRequests();
    expect(requests(), before);
    final gesture = await tester.startGesture(tester.getCenter(grid));
    await gesture.moveBy(const Offset(0, 32));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 300));
    await tester.pump();
    expect(requests(), before);
    await gesture.up();
    await settleRequests();
    expect(requests(), greaterThan(before));
  });

  Future<void> dismissLoginModal(WidgetTester tester) async {
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('关闭'), findsNothing);
  }

  testWidgets(
    'logged-out schedule entry opens the login modal instead of the login route',
    (tester) async {
      useTallViewport(tester);
      var loginRoutePushes = 0;
      await pumpPageWithLoginRouteProbe(
        tester,
        onLoginRoutePushed: () => loginRoutePushes++,
      );

      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.text('教务系统'), findsOneWidget);
      expect(find.text('登录后查看课表'), findsOneWidget);
      expect(find.text('整页登录路由'), findsNothing);
      expect(loginRoutePushes, 0);

      await dismissLoginModal(tester);

      // 关闭弹层后停留在页内登录引导，没有被整页登录路由替换。
      expect(find.text('登录后查看课表'), findsOneWidget);
      expect(find.text('整页登录路由'), findsNothing);
      expect(loginRoutePushes, 0);
    },
  );

  testWidgets(
    'dismissed login modal is reopened by the login action exactly once',
    (tester) async {
      useTallViewport(tester);
      var loginRoutePushes = 0;
      await pumpPageWithLoginRouteProbe(
        tester,
        onLoginRoutePushed: () => loginRoutePushes++,
      );
      await dismissLoginModal(tester);

      await tester.tap(find.widgetWithText(CampusButton, '登录教务系统'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.text('教务系统'), findsOneWidget);
      expect(find.text('整页登录路由'), findsNothing);
      expect(loginRoutePushes, 0);
    },
  );

  testWidgets('repeat login taps keep exactly one login modal', (tester) async {
    useTallViewport(tester);
    var loginRoutePushes = 0;
    await pumpPageWithLoginRouteProbe(
      tester,
      onLoginRoutePushed: () => loginRoutePushes++,
    );
    await dismissLoginModal(tester);

    // 同一帧内连续触发两次：在途守卫必须让第二次调用 no-op，不叠加弹层。
    final loginButton = find.widgetWithText(CampusButton, '登录教务系统');
    await tester.tap(loginButton, warnIfMissed: false);
    await tester.tap(loginButton, warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byTooltip('关闭'), findsOneWidget);
    expect(find.text('整页登录路由'), findsNothing);
    expect(loginRoutePushes, 0);
  });

  testWidgets(
    'verified login from the prompt refreshes the schedule only after the identity check',
    (tester) async {
      useTallViewport(tester);
      await TermRepository.instance.debugReset();
      final adapter = await installOfflineRequestAdapter();
      ScheduleService.instance.debugSetSnapshot(
        cachedSnapshotFor(
          '2025000001',
          '登录后刷新课程',
          ScheduleTermContext.current(),
        ),
      );

      var allowLogin = false;
      Future<bool> presenter(BuildContext context) async {
        if (!allowLogin) return false;
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '2025000001',
        );
        return true;
      }

      await tester.pumpWidget(
        MaterialApp(home: SchedulePage(loginPromptPresenter: presenter)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 入口弹层未被采纳：仍在登录引导页，且零请求。
      expect(find.text('登录后查看课表'), findsOneWidget);
      expect(adapter.requestLog, isEmpty);

      allowLogin = true;
      await tester.tap(find.widgetWithText(CampusButton, '登录教务系统'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // 身份已验证：采纳该 owner 的缓存并强制刷新（离线失败走缓存展示）。
      expect(find.text('登录后查看课表'), findsNothing);
      expect(find.text('登录后刷新课程'), findsWidgets);
      expect(find.textContaining('课表刷新失败'), findsOneWidget);
      expect(
        adapter.requestLog.where((entry) => entry.contains('xskbcx_cxXsKb')),
        isNotEmpty,
        reason: '身份验证通过后必须发起主课表刷新',
      );
    },
  );

  testWidgets(
    'login success without a verified identity neither refreshes nor shows any schedule',
    (tester) async {
      useTallViewport(tester);
      final adapter = await installOfflineRequestAdapter();
      ScheduleService.instance.debugSetSnapshot(
        cachedSnapshotFor(
          '2025000001',
          '不该被采纳的课程',
          ScheduleTermContext.current(),
        ),
      );

      var allowLogin = false;
      Future<bool> presenter(BuildContext context) async {
        if (!allowLogin) return false;
        // 弹层报告成功，但教务身份尚未就绪。
        return true;
      }

      await tester.pumpWidget(
        MaterialApp(home: SchedulePage(loginPromptPresenter: presenter)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      allowLogin = true;
      await tester.tap(find.widgetWithText(CampusButton, '登录教务系统'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('登录后查看课表'), findsOneWidget);
      expect(find.text('不该被采纳的课程'), findsNothing);
      expect(adapter.requestLog, isEmpty, reason: '身份不可验证时必须零请求');
    },
  );

  testWidgets(
    'more menu toggles non-current-week courses and persists the preference',
    (tester) async {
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
              courseName: '本周离散数学',
              teacherName: '王老师',
              weekday: 1,
              startLesson: 1,
              endLesson: 2,
              weekRange: '1-18周',
              classroom: 'A101',
              campus: '梁林校区',
              typeSymbol: '',
            ),
            CourseEntry(
              courseName: '非本周大学物理',
              teacherName: '李老师',
              weekday: 2,
              startLesson: 1,
              endLesson: 2,
              weekRange: '2周',
              classroom: 'B202',
              campus: '梁林校区',
              typeSymbol: '',
            ),
            CourseEntry(
              courseName: '被本周覆盖的冲突课',
              teacherName: '赵老师',
              weekday: 1,
              startLesson: 1,
              endLesson: 2,
              weekRange: '2周',
              classroom: 'C303',
              campus: '梁林校区',
              typeSymbol: '',
            ),
          ],
          scheduleUpdatedAt: DateTime.now(),
          changeRulesUpdatedAt: DateTime.now(),
        ),
      );

      await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 默认开启：本周课优先渲染，空槽位的非本周课（≤3周）也展示；同槽位冲突的非本周课隐藏。
      expect(find.text('本周离散数学'), findsOneWidget);
      expect(find.text('非本周大学物理'), findsOneWidget);
      expect(find.text('非本周'), findsOneWidget);
      expect(find.text('被本周覆盖的冲突课'), findsNothing);

      // 打开右上角更多菜单关闭「显示非本周课程」。
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('显示设置'));
      await advance(tester);
      await tester.ensureVisible(find.text('显示非本周课程：开'));
      await tester.pump();
      await tester.tap(find.text('显示非本周课程：开'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('本周离散数学'), findsOneWidget);
      expect(find.text('非本周大学物理'), findsNothing);
      expect(find.text('非本周'), findsNothing);
      expect(
        await tester.runAsync(
          () => AppPreferencesStore.instance.loadShowNonCurrentWeekCourses(),
        ),
        isFalse,
      );

      // 原始课表数据未被篡改。
      expect(
        ScheduleService.instance
            .preferredSnapshot(
              studentId: '2025000001',
              termContext: termContext,
            )
            ?.courses,
        hasLength(3),
      );

      // 重新进入课表页时，应自动恢复隐藏非本周课程的持久化偏好。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(const MaterialApp(home: SchedulePage()));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('本周离散数学'), findsOneWidget);
      expect(find.text('非本周大学物理'), findsNothing);

      // 再次通过菜单开启后恢复显示。
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('显示设置'));
      await advance(tester);
      await tester.ensureVisible(find.text('显示非本周课程：关'));
      await tester.pump();
      await tester.tap(find.text('显示非本周课程：关'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('本周离散数学'), findsOneWidget);
      expect(find.text('非本周大学物理'), findsOneWidget);
      expect(
        await tester.runAsync(
          () => AppPreferencesStore.instance.loadShowNonCurrentWeekCourses(),
        ),
        isTrue,
      );
    },
  );
}
