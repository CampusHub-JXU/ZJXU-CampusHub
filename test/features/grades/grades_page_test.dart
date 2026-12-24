import 'dart:async';

import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/features/grades/grades_model.dart';
import 'package:jxu_campus_hub/features/grades/grades_page.dart';
import 'package:jxu_campus_hub/features/grades/progress/academic_progress_model.dart';
import 'package:jxu_campus_hub/features/grades/widgets/grades_course_row.dart';
import 'package:jxu_campus_hub/shared/widgets/app_error_view.dart';
import 'package:jxu_campus_hub/shared/widgets/app_filter_chips.dart';
import 'package:jxu_campus_hub/shared/widgets/skeleton_box.dart';

import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await resetTestEnvironment();
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250001');
  });

  Future<void> pumpGradesPage(
    WidgetTester tester, {
    required List<Map<String, dynamic>> items,
    GradesFetcher? fetcher,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GradesPage(
            fetchGrades:
                fetcher ??
                (_, {bool forceRefresh = false}) async =>
                    items.map(GradeEntry.fromJson).toList(),
          ),
        ),
      ),
    );
    // Do not use pumpAndSettle: the page owns stagger/size animations and the
    // Linux coverage runner may keep scheduling frames. Also do not assume the
    // mocked Dio request finishes within a fixed number of pumps. Wait for the
    // first data-backed widget with a hard fake-time bound, then finish the
    // known 420ms entrance animation.
    for (
      var elapsed = Duration.zero;
      elapsed < const Duration(seconds: 5) &&
          find.byWidgetPredicate((w) => w is AppFilterChips).evaluate().isEmpty;
      elapsed += const Duration(milliseconds: 50)
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      find.byWidgetPredicate((w) => w is AppFilterChips),
      findsWidgets,
      reason: '成绩请求应在 5 秒测试时间内完成并渲染学期 chip',
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  Map<String, dynamic> grade(
    String course,
    String year,
    String semester, {
    String score = '85',
  }) => {
    'kcmc': course,
    'cj': score,
    'bfzcj': score,
    'jd': '3.8',
    'xf': '2.0',
    'xnmmc': year,
    'xqmmc': semester,
  };

  /// 学期筛选条（原 `ChoiceChip` 行已改为 `AppFilterChips` 渲染的自定义
  /// `InkWell` tab，选中项以 `Semantics(selected: …)` 标记）。
  Finder termChips() => find.byWidgetPredicate((w) => w is AppFilterChips);

  /// 学期筛选条内名为 [label] 的 chip 文字（限定筛选条内，避免同名片段）。
  Finder termChipText(String label) =>
      find.descendant(of: termChips(), matching: find.text(label));

  /// 学期筛选条内的选中态 tab：自定义 chip 通过 `Semantics(selected: true)`
  /// 标记选中项。
  Finder selectedTermTabs() => find.descendant(
    of: termChips(),
    matching: find.byWidgetPredicate(
      (w) => w is Semantics && (w.properties.selected ?? false),
    ),
  );

  String? selectedTermLabel(WidgetTester tester) {
    final selected = selectedTermTabs().evaluate();
    if (selected.length != 1) return null;
    return (find
                .descendant(
                  of: find.byWidget(selected.single.widget),
                  matching: find.byType(Text),
                )
                .evaluate()
                .first
                .widget
            as Text)
        .data;
  }

  testWidgets(
    'defaults to the latest available term and lists only its courses',
    (tester) async {
      await pumpGradesPage(
        tester,
        items: [
          grade('高等数学A', '2025-2026', '第二学期'),
          grade('线性代数', '2025-2026', '第二学期'),
          grade('大学英语', '2025-2026', '第一学期'),
          grade('程序设计', '2024-2025', '第二学期'),
        ],
      );

      // 默认选中最新学期（2025-2026 第二学期）
      expect(selectedTermLabel(tester), '2025–26 春');
      expect(find.text('学期绩点'), findsOneWidget);
      expect(find.text('高等数学A'), findsOneWidget);
      expect(find.text('线性代数'), findsOneWidget);
      // 其他学期课程不在当前学期列表中。
      expect(find.text('大学英语'), findsNothing);
      expect(find.text('程序设计'), findsNothing);
    },
  );

  testWidgets('falls back to latest available term when current is absent', (
    tester,
  ) async {
    await pumpGradesPage(
      tester,
      items: [
        grade('程序设计', '2024-2025', '第二学期'),
        grade('思政课', '2024-2025', '第一学期'),
      ],
    );

    // 最新可用学期为 2024-2025 第二学期
    expect(selectedTermLabel(tester), '2024–25 春');
    expect(find.text('程序设计'), findsOneWidget);
    expect(find.text('思政课'), findsNothing);
  });

  testWidgets('distribution card and stats reflect only the selected term', (
    tester,
  ) async {
    await pumpGradesPage(
      tester,
      items: [
        grade('高等数学A', '2025-2026', '第二学期', score: '95'),
        grade('大学英语', '2024-2025', '第二学期', score: '40'),
      ],
    );

    // 高等数学A(优)在最新学期，大学英语(不及格)在另一学期。
    expect(find.text('高等数学A'), findsOneWidget);
    expect(find.text('大学英语'), findsNothing);
    // 分布图例只统计当前学期：1 门优，没有不及格。
    expect(find.text('优 1'), findsOneWidget);
    expect(find.text('不及格 1'), findsNothing);
    // 课程数 1。
    expect(find.text('1'), findsWidgets);
  });

  testWidgets('search filters within the selected term only', (tester) async {
    await pumpGradesPage(
      tester,
      items: [
        grade('高等数学A', '2025-2026', '第二学期'),
        grade('线性代数', '2025-2026', '第二学期'),
        grade('大学英语', '2025-2026', '第一学期'),
      ],
    );

    // 搜索默认收起，点 AppBar 搜索图标才展开。
    expect(find.byType(EditableText), findsNothing);
    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), '高等');
    await tester.pump();

    expect(find.text('高等数学A'), findsOneWidget);
    // 第一学期的大学英语不在搜索结果中（搜索仅作用于当前学期）。
    expect(find.text('线性代数'), findsNothing);
    expect(find.text('大学英语'), findsNothing);
  });

  testWidgets('term chips end with 全部, which shows every term', (tester) async {
    await pumpGradesPage(
      tester,
      items: [
        grade('高等数学A', '2025-2026', '第二学期'),
        grade('大学英语', '2024-2025', '第二学期'),
      ],
    );

    final labels = tester
        .widgetList<Text>(
          find.descendant(of: termChips(), matching: find.byType(Text)),
        )
        .map((t) => t.data)
        .toList();
    // 最新在前，「全部」固定末尾。
    expect(labels, ['2025–26 春', '2024–25 春', '全部']);

    await tester.tap(termChipText('全部'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(selectedTermLabel(tester), '全部');
    expect(find.text('总绩点'), findsOneWidget);
    expect(find.text('高等数学A'), findsOneWidget);
    expect(find.text('大学英语'), findsOneWidget);
  });

  testWidgets('sort toggle cycles score, term and credits', (tester) async {
    await pumpGradesPage(
      tester,
      items: [
        {...grade('低分课', '2025-2026', '第二学期', score: '61'), 'xf': '4.0'},
        grade('高分课', '2025-2026', '第二学期', score: '96'),
        {...grade('中分课', '2025-2026', '第二学期', score: '78'), 'xf': '1.0'},
      ],
    );

    List<String> order() => tester
        .widgetList<GradesCourseRow>(find.byType(GradesCourseRow))
        .map((row) => row.grade.courseName)
        .toList();

    expect(find.text('按成绩 ↓'), findsOneWidget);
    expect(order(), ['高分课', '中分课', '低分课']);

    await tester.tap(find.byKey(const Key('grades_sort_toggle')));
    await tester.pump();
    expect(find.text('按学期'), findsOneWidget);
    // 同一学期保持教务原始顺序。
    expect(order(), ['低分课', '高分课', '中分课']);

    await tester.tap(find.byKey(const Key('grades_sort_toggle')));
    await tester.pump();
    expect(find.text('按学分'), findsOneWidget);
    // 4 学分 → 2 学分 → 1 学分。
    expect(order(), ['低分课', '高分课', '中分课']);

    await tester.tap(find.byKey(const Key('grades_sort_toggle')));
    await tester.pump();
    expect(find.text('按成绩 ↓'), findsOneWidget);
  });

  testWidgets('first load shows skeleton instead of a full-page spinner', (
    tester,
  ) async {
    final pending = Completer<List<GradeEntry>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GradesPage(
            fetchGrades: (_, {bool forceRefresh = false}) => pending.future,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SkeletonBox), findsWidgets);
    expect(find.text('正在获取成绩…'), findsOneWidget);
    expect(find.text('--'), findsWidgets);
    // 只剩状态行里 12px 的小 spinner，没有整页转圈。
    final spinnerBoxes = tester.widgetList<SizedBox>(
      find.ancestor(
        of: find.byType(CircularProgressIndicator),
        matching: find.byType(SizedBox),
      ),
    );
    expect(spinnerBoxes.every((box) => (box.width ?? 0) <= 12), isTrue);

    pending.complete([
      GradeEntry.fromJson(grade('高等数学A', '2025-2026', '第二学期')),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(SkeletonBox), findsNothing);
    expect(find.text('高等数学A'), findsOneWidget);
  });

  testWidgets('refresh keeps grades visible and reports failure inline', (
    tester,
  ) async {
    var calls = 0;
    final refresh = Completer<List<GradeEntry>>();
    await pumpGradesPage(
      tester,
      items: const [],
      fetcher: (_, {bool forceRefresh = false}) {
        calls++;
        if (calls == 1) {
          return Future.value([
            GradeEntry.fromJson(grade('高等数学A', '2025-2026', '第二学期')),
          ]);
        }
        return refresh.future;
      },
    );

    await tester.tap(find.byTooltip('刷新'));
    await tester.pump();
    // 刷新中：旧成绩保留，状态行提示正在刷新。
    expect(find.text('高等数学A'), findsOneWidget);
    expect(find.textContaining('正在刷新'), findsOneWidget);

    refresh.completeError(Exception('网络不可用'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('高等数学A'), findsOneWidget);
    expect(find.textContaining('· 刷新失败'), findsOneWidget);
    expect(find.byType(AppErrorView), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('缺失学分不显示为零，不用部分数据计算总学分与绩点', (tester) async {
    await pumpGradesPage(
      tester,
      items: [
        grade('已知', '2025-2026', '第二学期'),
        grade('未知', '2025-2026', '第二学期')..remove('xf'),
        grade('零学分', '2025-2026', '第二学期')..['xf'] = '0',
      ],
    );
    expect(find.textContaining('-- 学分'), findsOneWidget);
    expect(find.textContaining('0 学分'), findsOneWidget);
    expect(find.text('--'), findsNWidgets(2));
  });

  testWidgets('360 wide at 1.5x text renders without overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: GradesPage(
            fetchGrades: (_, {bool forceRefresh = false}) async => [
              GradeEntry.fromJson({
                ...grade('一门名字非常非常长的专业核心课程实验与实践', '2025-2026', '第二学期'),
                'khfsmc': '考试',
              }),
              GradeEntry.fromJson(
                grade('体育', '2025-2026', '第一学期', score: '52'),
              ),
              GradeEntry.fromJson(grade('大学英语', '2024-2025', '第二学期')),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(GradesCourseRow), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(termChipText('全部'));
    await tester.tap(termChipText('全部'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  Future<void> pumpLoginView(
    WidgetTester tester, {
    required bool automaticLoginPaused,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: buildGradesLoginView(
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
    expect(find.text('登录后查看成绩'), findsNothing);
  });

  testWidgets('not paused keeps the original login guidance', (tester) async {
    await pumpLoginView(tester, automaticLoginPaused: false);

    expect(find.text('登录后查看成绩'), findsOneWidget);
    expect(find.textContaining('成绩查询依赖教务系统会话'), findsOneWidget);
    expect(find.text('登录教务系统'), findsOneWidget);
    expect(find.text('需要手动登录'), findsNothing);
  });

  // ── 身份隔离：账号切换 / 迟到结果 / 登出 ──────────────────────────────────

  Future<void> pumpGradesPageWithFetcher(
    WidgetTester tester,
    GradesFetcher fetcher,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GradesPage(fetchGrades: fetcher)),
      ),
    );
  }

  Future<void> pumpUntilFound(
    WidgetTester tester,
    Finder finder, {
    String? reason,
  }) async {
    for (
      var elapsed = Duration.zero;
      elapsed < const Duration(seconds: 5) && finder.evaluate().isEmpty;
      elapsed += const Duration(milliseconds: 50)
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finder, findsWidgets, reason: reason);
  }

  testWidgets('switching account clears the previous owner grades', (
    tester,
  ) async {
    Future<List<GradeEntry>> fetcher(
      String studentId, {
      bool forceRefresh = false,
    }) async {
      if (studentId == '20250002') {
        return [
          GradeEntry.fromJson(grade('B的课程', '2026-2027', '第一学期')),
          GradeEntry.fromJson(grade('B的旧课', '2025-2026', '第二学期')),
        ];
      }
      return [GradeEntry.fromJson(grade('A的课程', '2025-2026', '第二学期'))];
    }

    await pumpGradesPageWithFetcher(tester, fetcher);
    await pumpUntilFound(tester, find.text('A的课程'));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'A的课程');
    await tester.pump();
    expect(find.widgetWithText(GradesCourseRow, 'A的课程'), findsOneWidget);

    // debugSetSession 只改状态不通知；markLoggedIn 才让页面收到身份变化通知。
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250002');
    await ZhengfangAuth.instance.markLoggedIn();
    await tester.pump();
    await pumpUntilFound(
      tester,
      find.text('B的课程'),
      reason: '账号切换后应拉取并展示新账号的成绩',
    );
    await tester.pump(const Duration(milliseconds: 500));

    // 新账号数据可见；旧账号课程、搜索词与学期选择都不得残留。
    expect(find.text('B的课程'), findsOneWidget);
    expect(find.text('A的课程'), findsNothing);
    // 搜索框随身份切换收起并清空关键字。
    expect(find.byType(EditableText), findsNothing);
    // B 账号按自己的最新学期重新默认选择，不沿用 A 的学期 key。
    expect(selectedTermLabel(tester), '2026–27 秋');
  });

  testWidgets('late result from the previous owner is discarded', (
    tester,
  ) async {
    final aCompleter = Completer<List<GradeEntry>>();

    Future<List<GradeEntry>> fetcher(
      String studentId, {
      bool forceRefresh = false,
    }) {
      if (studentId == '20250002') {
        return Future.value([
          GradeEntry.fromJson(grade('B的课程', '2025-2026', '第二学期')),
        ]);
      }
      return aCompleter.future;
    }

    await pumpGradesPageWithFetcher(tester, fetcher);
    await tester.pump();
    expect(find.text('正在获取成绩…'), findsOneWidget);

    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250002');
    await ZhengfangAuth.instance.markLoggedIn();
    await tester.pump();
    await pumpUntilFound(tester, find.text('B的课程'));
    await tester.pump(const Duration(milliseconds: 500));

    // A 账号的请求此时才迟到完成，不得覆盖 B 账号的页面。
    aCompleter.complete([
      GradeEntry.fromJson(grade('A的课程', '2025-2026', '第二学期')),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('B的课程'), findsOneWidget);
    expect(find.text('A的课程'), findsNothing);
    expect(find.text('正在获取成绩…'), findsNothing);
  });

  testWidgets(
    'failed fetch for the new owner shows an error without old grades',
    (tester) async {
      Future<List<GradeEntry>> fetcher(
        String studentId, {
        bool forceRefresh = false,
      }) async {
        if (studentId == '20250002') {
          throw Exception('B 查询失败');
        }
        return [GradeEntry.fromJson(grade('A的课程', '2025-2026', '第二学期'))];
      }

      await pumpGradesPageWithFetcher(tester, fetcher);
      await pumpUntilFound(tester, find.text('A的课程'));
      await tester.pump(const Duration(milliseconds: 500));

      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250002',
      );
      await ZhengfangAuth.instance.markLoggedIn();
      await tester.pump();
      await pumpUntilFound(
        tester,
        find.byType(AppErrorView),
        reason: 'B 账号首次拉取失败且无同账号数据时应显示错误态',
      );

      // 不能因为旧账号有数据就只弹 toast 并继续展示 A 的成绩。
      expect(find.text('A的课程'), findsNothing);
      expect(find.textContaining('获取成绩失败'), findsOneWidget);

      // 推进 SnackBar 计时器，避免测试结束时留下 pending timer。
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('A的课程'), findsNothing);
    },
  );

  testWidgets('same-account re-login invalidates the prior in-flight fetch', (
    tester,
  ) async {
    final firstCompleter = Completer<List<GradeEntry>>();
    var callCount = 0;

    Future<List<GradeEntry>> fetcher(
      String studentId, {
      bool forceRefresh = false,
    }) {
      callCount++;
      if (callCount == 1) return firstCompleter.future;
      return Future.value([
        GradeEntry.fromJson(grade('A的新课程', '2025-2026', '第二学期')),
      ]);
    }

    await pumpGradesPageWithFetcher(tester, fetcher);
    await tester.pump();
    expect(find.text('正在获取成绩…'), findsOneWidget);

    // 同账号重登：active/studentId 不变，仅身份修订推进。
    ZhengfangAuth.instance.debugSetSession(
      active: true,
      studentId: '20250001',
      forceRevision: true,
    );
    await ZhengfangAuth.instance.markLoggedIn();
    await tester.pump();
    await pumpUntilFound(
      tester,
      find.text('A的新课程'),
      reason: '同账号重登应作废旧在途请求并重新拉取',
    );
    await tester.pump(const Duration(milliseconds: 500));

    // 重登前的旧请求迟到完成，不得覆盖新会话结果。
    firstCompleter.complete([
      GradeEntry.fromJson(grade('A的旧课程', '2025-2026', '第二学期')),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('A的新课程'), findsOneWidget);
    expect(find.text('A的旧课程'), findsNothing);
  });

  testWidgets('logout clears the previous owner grades', (tester) async {
    Future<List<GradeEntry>> fetcher(
      String studentId, {
      bool forceRefresh = false,
    }) async {
      if (studentId == '20250002') {
        return [GradeEntry.fromJson(grade('B的课程', '2025-2026', '第二学期'))];
      }
      return [GradeEntry.fromJson(grade('A的课程', '2025-2026', '第二学期'))];
    }

    await pumpGradesPageWithFetcher(tester, fetcher);
    await pumpUntilFound(tester, find.text('A的课程'));
    await tester.pump(const Duration(milliseconds: 500));

    await ZhengfangAuth.instance.markLoggedOut();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('A的课程'), findsNothing);
    expect(find.text('登录后查看成绩'), findsOneWidget);

    // 登出后换人登录：旧账号成绩不得复活。
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250002');
    await ZhengfangAuth.instance.markLoggedIn();
    await tester.pump();
    await pumpUntilFound(tester, find.text('B的课程'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('B的课程'), findsOneWidget);
    expect(find.text('A的课程'), findsNothing);

    // 登出按既有行为会拉起教务登录弹窗；推进动画与其内部异步，
    // 避免测试结束时留下未完成的帧调度。
    await tester.pump(const Duration(seconds: 5));
  });

  group('课程成绩 / 学业进度分段', () {
    const report = AcademicProgressReport(
      summary: AcademicProgressSummary(gpa: '3.456'),
      roots: [],
    );

    testWidgets('玻璃分段拖选松手才加载学业进度，返回键退出成绩页', (tester) async {
      var reportCalls = 0;
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      Navigator.of(tester.element(find.byType(Scaffold))).push(
        MaterialPageRoute<void>(
          builder: (_) => GradesPage(
            fetchGrades: (_, {bool forceRefresh = false}) async => [
              GradeEntry.fromJson(grade('高等数学A', '2025-2026', '2')),
            ],
            fetchReport: ({bool forceRefresh = false}) async {
              reportCalls++;
              return report;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CampusGlassButtonGroup), findsOneWidget);
      expect(find.byType(CampusCard), findsWidgets);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('课程成绩')),
      );
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveTo(tester.getCenter(find.text('学业进度')));
      await tester.pump();
      expect(reportCalls, 0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(reportCalls, 1);
      expect(find.text('3.456'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(GradesPage), findsNothing);
    });

    testWidgets('学业进度首次切换才请求，切回成绩不重复请求', (tester) async {
      var gradeCalls = 0;
      var reportCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GradesPage(
            fetchGrades: (_, {bool forceRefresh = false}) async {
              gradeCalls++;
              return [GradeEntry.fromJson(grade('高等数学A', '2025-2026', '2'))];
            },
            fetchReport: ({bool forceRefresh = false}) async {
              reportCalls++;
              return report;
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(gradeCalls, 1);
      expect(reportCalls, 0, reason: '学业明细代价高，未切到分段前不请求');

      await tester.tap(find.text('学业进度'));
      await tester.pump();
      await tester.pump();
      expect(reportCalls, 1);
      expect(find.text('3.456'), findsOneWidget);
      // 学业分段的 AppBar 只剩刷新，没有列表 / 树状图切换，也没有成绩搜索。
      expect(find.byTooltip('刷新'), findsOneWidget);
      expect(find.byTooltip('树状图'), findsNothing);
      expect(find.byTooltip('列表'), findsNothing);
      expect(find.byTooltip('搜索'), findsNothing);

      await tester.tap(find.text('课程成绩'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('搜索'), findsOneWidget);
      expect(gradeCalls, 1);
      expect(reportCalls, 1);
    });

    testWidgets('从学业进度进入时不提前请求成绩', (tester) async {
      var gradeCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GradesPage(
            initialView: GradesPageView.progress,
            fetchGrades: (_, {bool forceRefresh = false}) async {
              gradeCalls++;
              return const [];
            },
            fetchReport: ({bool forceRefresh = false}) async => report,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('3.456'), findsOneWidget);
      expect(gradeCalls, 0);

      await tester.tap(find.text('课程成绩'));
      await tester.pump();
      expect(gradeCalls, 1);
    });
  });
}
