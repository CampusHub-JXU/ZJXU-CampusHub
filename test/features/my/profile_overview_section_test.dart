import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:jxu_campus_hub/features/my/profile_overview.dart';
import 'package:jxu_campus_hub/features/my/widgets/profile_overview_section.dart';
import 'package:jxu_campus_hub/shared/widgets/plain_list.dart';

import '../../helpers/pump_app.dart';

void main() {
  testWidgets('disabled renders nothing and does not invoke loader', (
    tester,
  ) async {
    var calls = 0;
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: false,
        loader: () async {
          calls++;
          return const ProfileOverview(gpa: 3.85);
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(calls, 0);
    expect(find.text('学习概览'), findsNothing);
    expect(find.text('--'), findsNothing);
  });

  testWidgets('becomes enabled triggers loader and shows overview', (
    tester,
  ) async {
    var calls = 0;
    Future<ProfileOverview> loader() async {
      calls++;
      return const ProfileOverview(gpa: 3.85);
    }

    await pumpApp(
      tester,
      ProfileOverviewSection(enabled: false, loader: loader),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('学习概览'), findsNothing);

    await pumpApp(
      tester,
      ProfileOverviewSection(enabled: true, loader: loader),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('学习概览'), findsOneWidget);
    expect(find.text('3.85'), findsOneWidget);
  });

  testWidgets(
    'full data renders GPA, average, credits, zero balance as ￥0, term, and freshness',
    (tester) async {
      final now = DateTime(2026, 12, 6, 14, 30);
      final overview = ProfileOverview(
        termLabel: '2025-2026 第一学期',
        gpa: 3.854,
        averageScore: 88.64,
        earnedCredits: 92.0,
        requiredCredits: 160.0,
        cardBalance: 0,
        gradesUpdatedAt: DateTime(2026, 12, 6, 14, 15),
        progressUpdatedAt: DateTime(2026, 12, 6, 12, 0),
        balanceUpdatedAt: DateTime(2026, 12, 6, 14, 20),
      );

      await pumpApp(
        tester,
        ProfileOverviewSection(
          enabled: true,
          loader: () async => overview,
          now: () => now,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('学习概览'), findsOneWidget);
      expect(find.text('2025-2026 第一学期'), findsOneWidget);
      expect(find.text('3.85'), findsOneWidget);
      expect(find.text('88.6'), findsOneWidget);
      expect(find.text('92/160'), findsOneWidget);
      expect(find.text('￥0'), findsOneWidget);
      expect(find.text('更新于 10 分钟前'), findsOneWidget);
      expect(find.text('--'), findsNothing);
    },
  );

  testWidgets(
    'partial data displays present values and -- in outlineVariant for missing fields',
    (tester) async {
      final now = DateTime(2026, 12, 6, 14, 30);
      final overview = ProfileOverview(
        earnedCredits: 45.5,
        cardBalance: 18.5,
        balanceUpdatedAt: DateTime(2026, 12, 5, 10, 0),
      );

      await pumpApp(
        tester,
        ProfileOverviewSection(
          enabled: true,
          loader: () async => overview,
          now: () => now,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('45.5'), findsOneWidget);
      expect(find.text('￥18.50'), findsOneWidget);
      expect(find.text('--'), findsNWidgets(2));
      expect(find.text('更新于昨天'), findsOneWidget);

      final context = tester.element(find.byType(ProfileOverviewSection));
      final expectedColor = Theme.of(context).colorScheme.outlineVariant;
      final dashTexts = tester.widgetList<Text>(find.text('--'));
      for (final text in dashTexts) {
        expect(text.style?.color, expectedColor);
      }
    },
  );

  testWidgets('empty overview shows honest empty hint with no -- grid', (
    tester,
  ) async {
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('学习概览'), findsOneWidget);
    expect(find.text('暂无缓存数据，打开成绩、学业进度或一卡通后会自动汇总'), findsOneWidget);
    expect(find.text('--'), findsNothing);
    expect(find.text('￥0'), findsNothing);
  });

  testWidgets('loader exception falls back to empty state without crashing', (
    tester,
  ) async {
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => throw StateError('cache read error'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('暂无缓存数据，打开成绩、学业进度或一卡通后会自动汇总'), findsOneWidget);
    expect(find.text('--'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360dp width with textScaler 2.0 renders without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 12, 6, 14, 30);
    final overview = ProfileOverview(
      termLabel: '2025-2026 第一学期',
      gpa: 3.92,
      averageScore: 91.5,
      earnedCredits: 128.5,
      requiredCredits: 160.5,
      cardBalance: 1234.56,
      gradesUpdatedAt: DateTime(2026, 12, 6, 11, 30),
    );

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 800),
          textScaler: TextScaler.linear(2.0),
        ),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: kPlainListGutter,
                vertical: AppSpacing.xl,
              ),
              child: ProfileOverviewSection(
                enabled: true,
                loader: () async => overview,
                now: () => now,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('学习概览'), findsOneWidget);
    expect(find.text('3.92'), findsOneWidget);
    expect(find.text('128.5/160.5'), findsOneWidget);
    expect(find.text('￥1234.56'), findsOneWidget);
    expect(find.text('更新于 3 小时前'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
