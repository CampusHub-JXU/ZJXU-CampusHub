import 'dart:async';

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
    'full data renders GPA, average, credits, zero balance, term without a timestamp',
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
      expect(find.text('0 元'), findsOneWidget);
      expect(find.text('14:20 更新'), findsNothing);
      expect(find.text('--'), findsNothing);
    },
  );

  testWidgets(
    'partial data displays present values and readable placeholders',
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
      expect(find.text('18.50 元'), findsOneWidget);
      expect(find.text('--'), findsNWidgets(2));
      expect(find.text('12月5日 10:00 更新'), findsNothing);

      final context = tester.element(find.byType(ProfileOverviewSection));
      final expectedColor = Theme.of(context).colorScheme.onSurfaceVariant;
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
    expect(find.text('暂无数据'), findsOneWidget);
    expect(find.text('--'), findsNothing);
    expect(find.text('0 元'), findsNothing);
  });

  testWidgets('loader exception shows failure and retry', (tester) async {
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => throw StateError('cache read error'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.byTooltip('刷新概览'), findsOneWidget);
    expect(find.text('--'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (width, scale) in [(360.0, 2.0), (400.0, 1.0), (440.0, 1.3)]) {
    testWidgets(
      '${width}dp width with textScaler $scale renders without overflow',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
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
            data: MediaQueryData(
              size: Size(width, 800),
              textScaler: TextScaler.linear(scale),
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
                    refresher: () async => overview,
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
        expect(find.text('1234.56 元'), findsOneWidget);
        expect(find.text('11:30 更新'), findsNothing);
        final gpa = tester.getCenter(find.text('3.92'));
        final rows = [
          '均分',
          '已获学分',
          '一卡通余额',
        ].map((s) => tester.getCenter(find.text(s))).toList();
        expect(rows.every((p) => p.dx > gpa.dx), isTrue);
        expect(rows[0].dy, lessThan(rows[1].dy));
        expect(rows[1].dy, lessThan(rows[2].dy));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('empty cache auto-refreshes once and shows remote data', (
    tester,
  ) async {
    var refreshes = 0;
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(),
        refresher: () async {
          refreshes++;
          return const ProfileOverview(gpa: 3.66, cardBalance: 12);
        },
        needsAutoRefresh: (_) => true,
      ),
    );
    await tester.pumpAndSettle();

    expect(refreshes, 1);
    expect(find.text('3.66'), findsOneWidget);
    expect(find.text('12 元'), findsOneWidget);
    expect(find.text('暂无数据'), findsNothing);
  });

  testWidgets('auto-refresh runs at most once per identity/session', (
    tester,
  ) async {
    var refreshes = 0;
    Future<ProfileOverview> refresher() async {
      refreshes++;
      return const ProfileOverview(gpa: 3.5);
    }

    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(),
        refresher: refresher,
        needsAutoRefresh: (_) => true,
      ),
    );
    await tester.pumpAndSettle();
    expect(refreshes, 1);

    // 同 State 重建（enabled 恒为 true）不应再次自动刷新。
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(),
        refresher: refresher,
        needsAutoRefresh: (_) => true,
      ),
    );
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets('manual refresh button refetches and updates the overview', (
    tester,
  ) async {
    var refreshes = 0;
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(gpa: 3.10),
        refresher: () async {
          refreshes++;
          return const ProfileOverview(gpa: 3.95);
        },
        needsAutoRefresh: (_) => false,
      ),
    );
    await tester.pumpAndSettle();

    expect(refreshes, 0);
    expect(find.text('3.10'), findsOneWidget);
    expect(find.text('刷新失败'), findsNothing);
    expect(find.byKey(const Key('profile_overview_refresh')), findsOneWidget);

    await tester.tap(find.byKey(const Key('profile_overview_refresh')));
    await tester.pumpAndSettle();

    expect(refreshes, 1);
    expect(find.text('3.95'), findsOneWidget);
    expect(find.text('3.10'), findsNothing);
  });

  testWidgets('refresh shows a spinner while in flight', (tester) async {
    final completer = Completer<ProfileOverview>();
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(gpa: 3.10),
        refresher: () => completer.future,
        needsAutoRefresh: (_) => false,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('profile_overview_refresh')));
    await tester.pump();

    expect(
      find.byKey(const Key('profile_overview_refreshing')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('profile_overview_refresh')), findsNothing);

    completer.complete(const ProfileOverview(gpa: 3.95));
    await tester.pumpAndSettle();
    expect(find.text('3.95'), findsOneWidget);
  });

  testWidgets('refresh failure keeps last overview and never fabricates data', (
    tester,
  ) async {
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(gpa: 3.10),
        refresher: () async => throw StateError('remote down'),
        needsAutoRefresh: (_) => false,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('profile_overview_refresh')));
    await tester.pumpAndSettle();

    expect(find.text('3.10'), findsOneWidget);
    expect(find.text('刷新失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto-refresh failure leaves an honest empty state', (
    tester,
  ) async {
    await pumpApp(
      tester,
      ProfileOverviewSection(
        enabled: true,
        loader: () async => const ProfileOverview(),
        refresher: () async => throw StateError('remote down'),
        needsAutoRefresh: (_) => true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('刷新失败'), findsOneWidget);
    expect(find.text('--'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
