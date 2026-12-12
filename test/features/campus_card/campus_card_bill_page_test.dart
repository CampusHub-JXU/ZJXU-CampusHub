import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/network_epoch.dart';
import 'package:jxu_campus_hub/core/network/webvpn_routes.dart';
import 'package:jxu_campus_hub/app/theme.dart';
import 'package:jxu_campus_hub/core/theme/app_colors.dart';
import 'package:jxu_campus_hub/features/campus_card/campus_card_bill_gateway.dart';
import 'package:jxu_campus_hub/features/campus_card/campus_card_bill_page.dart';
import 'package:jxu_campus_hub/features/campus_card/campus_card_consumption.dart';
import 'package:jxu_campus_hub/features/campus_card/campus_card_service.dart';
import 'package:jxu_campus_hub/shared/widgets/skeleton_box.dart';

import '../../helpers/credential_store_test_ext.dart';
import '../../helpers/fake_inappwebview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CampusCardConsumptionSummary buildSampleSummary({DateTime? fetchedAt}) {
    return CampusCardConsumptionSummary(
      todaySpend: 14.6,
      cardBalance: 48.2,
      weekSpend: 68.5,
      monthSpend: 215.0,
      recent: [
        CampusCardConsumptionEntry(
          date: DateTime(2026, 11, 16),
          location: '梅园餐厅二楼',
          amount: 11.0,
        ),
        CampusCardConsumptionEntry(
          date: DateTime(2026, 11, 16),
          location: '梅园餐厅一楼',
          amount: 3.6,
        ),
      ],
      meals: const [
        CampusCardMealSpend(label: '早餐', amount: 3.6),
        CampusCardMealSpend(label: '午餐', amount: 15.0),
        CampusCardMealSpend(label: '晚餐', amount: 64.5),
      ],
      dailyTrend: const [
        CampusCardDaySpend(label: '11-10', amount: 12.0, count: 2),
        CampusCardDaySpend(label: '11-12', amount: 18.5, count: 3),
        CampusCardDaySpend(label: '11-14', amount: 9.0, count: 1),
        CampusCardDaySpend(label: '11-16', amount: 14.6, count: 2),
      ],
      fetchedAt: fetchedAt ?? DateTime.now(),
    );
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    AuthSessionPersistence.instance
      ..debugReset()
      ..debugDisableFileLock = true;
    UnifiedAuthService.instance.debugReset();
    CampusCardService.instance.debugReset();

    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'casuser',
    );
    await CredentialStore.instance.saveUnifiedAuthSession('casuser');
    AuthSessionPersistence.instance
      ..debugReset()
      ..debugDisableFileLock = true;
  });

  tearDown(() {
    AuthSessionPersistence.instance
      ..debugReset()
      ..debugDisableFileLock = true;
  });

  testWidgets('renders stats, recent consumption, meals, and daily trend', (
    tester,
  ) async {
    CampusCardService.instance.debugConsumptionFetcher = () async =>
        buildSampleSummary();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightThemeFor(AppColors.primary),
        home: const CampusCardBillPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('校园卡账单'), findsOneWidget);
    expect(find.text('48.20'), findsOneWidget);
    expect(find.text('今日消费'), findsOneWidget);
    expect(find.text('14.60'), findsWidgets);
    expect(find.text('本周消费'), findsOneWidget);
    expect(find.text('68.50'), findsOneWidget);
    expect(find.text('本月消费'), findsOneWidget);
    expect(find.text('215.00'), findsOneWidget);

    expect(find.text('梅园餐厅二楼'), findsOneWidget);
    expect(find.text('11.00'), findsWidgets);
    expect(find.text('早餐'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('晚餐'), findsOneWidget);
    expect(find.text('11-16 · 2笔'), findsOneWidget);
  });

  testWidgets('loading shows skeleton boxes and resolves cleanly', (
    tester,
  ) async {
    final pending = Completer<CampusCardConsumptionSummary?>();
    CampusCardService.instance.debugConsumptionFetcher = () => pending.future;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightThemeFor(AppColors.primary),
        home: const CampusCardBillPage(),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(SkeletonBox), findsWidgets);

    pending.complete(buildSampleSummary());
    await tester.pumpAndSettle();

    expect(find.byType(SkeletonBox), findsNothing);
    expect(find.text('梅园餐厅二楼'), findsOneWidget);
  });

  testWidgets('failure without cache shows error view and H5 fallback works', (
    tester,
  ) async {
    var h5Tapped = 0;
    CampusCardService.instance.debugConsumptionFetcher = () async => null;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightThemeFor(AppColors.primary),
        home: CampusCardBillPage(onOpenH5: () => h5Tapped++),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('去官方页面查看'), findsOneWidget);
    await tester.tap(find.text('去官方页面查看'));
    await tester.pumpAndSettle();
    expect(h5Tapped, 1);
  });

  testWidgets(
    'restores stale disk bill before network and keeps its time on failure',
    (tester) async {
      final service = CampusCardService.instance;
      final fetchedAt = DateTime.now().subtract(const Duration(hours: 1));
      service.debugConsumptionFetcher = () async =>
          buildSampleSummary(fetchedAt: fetchedAt);
      await service.fetchConsumption();
      service.debugReset();
      final pending = Completer<CampusCardConsumptionSummary?>();
      service.debugConsumptionFetcher = () => pending.future;
      await tester.pumpWidget(const MaterialApp(home: CampusCardBillPage()));
      await tester.pump();
      expect(find.text('梅园餐厅二楼'), findsOneWidget);
      expect(find.textContaining('正在刷新'), findsOneWidget);
      pending.complete(null);
      await tester.pumpAndSettle();
      expect(find.text('梅园餐厅二楼'), findsOneWidget);
      expect(find.textContaining('· 刷新失败'), findsOneWidget);
      expect(service.cachedConsumption?.fetchedAt, fetchedAt);
    },
  );

  testWidgets('360px narrow screen with 1.5x text scale does not overflow', (
    tester,
  ) async {
    CampusCardService.instance.debugConsumptionFetcher = () async =>
        buildSampleSummary();

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 740),
          textScaler: TextScaler.linear(1.5),
        ),
        child: MaterialApp(
          theme: AppTheme.darkThemeFor(AppColors.primary),
          home: const CampusCardBillPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('梅园餐厅二楼'), findsOneWidget);
  });

  group('CampusCardBillGateway URL validation', () {
    test('classifyLoadedUrl distinguishes ready, intermediate, auth, and error URLs', () {
      expect(
        CampusCardBillGateway.classifyLoadedUrl(
          'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form',
        ),
        CampusCardBillLoadOutcome.ready,
      );
      expect(
        CampusCardBillGateway.classifyLoadedUrl(
          WebVpnRoutes.buildProxyUrl(
            'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form',
          ),
        ),
        CampusCardBillLoadOutcome.ready,
      );

      for (final intermediate in [
        null,
        '',
        'about:blank',
        'https://newca.zjxu.edu.cn/casClient/login/ydd',
        'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html',
        'https://webvpn.zjxu.edu.cn/https/${WebVpnRoutes.hostPrefixes['mobilehall.zjxu.edu.cn']}/mportal/start/ssoLogin.html',
        'https://mobilehall.zjxu.edu.cn/casClient/login?ticket=ST-12345',
      ]) {
        expect(
          CampusCardBillGateway.classifyLoadedUrl(intermediate),
          CampusCardBillLoadOutcome.intermediate,
          reason: 'Expected intermediate for $intermediate',
        );
      }

      for (final authUrl in [
        'https://newca.zjxu.edu.cn/cas/login?service=https%3A%2F%2Fmobilehall.zjxu.edu.cn',
        'https://webvpn.zjxu.edu.cn/login',
        'https://webvpn.zjxu.edu.cn/m/portal',
        'https://webvpn.zjxu.edu.cn/https/${WebVpnRoutes.hostPrefixes['newca.zjxu.edu.cn'] ?? '777264'}/cas/login',
        'https://mobilehall.zjxu.edu.cn/webroot/decision/login',
      ]) {
        expect(
          CampusCardBillGateway.classifyLoadedUrl(authUrl),
          CampusCardBillLoadOutcome.authFailure,
          reason: 'Expected authFailure for $authUrl',
        );
      }

      expect(
        CampusCardBillGateway.classifyLoadedUrl(
          'https://mobilehall.zjxu.edu.cn/error.html',
        ),
        CampusCardBillLoadOutcome.errorPage,
      );
    });

    test(
      'ignores intermediate onLoadStop and only readies on FineReport URL',
      () async {
        final previousPlatform = InAppWebViewPlatform.instance;
        final fakePlatform = _HeadlessBillFakePlatform(
          loadSequence: const [
            'https://newca.zjxu.edu.cn/casClient/login/ydd',
            'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html',
            'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form',
          ],
        );
        InAppWebViewPlatform.instance = fakePlatform;
        CampusCardBillGateway.instance.debugReset();
        addTearDown(() {
          CampusCardBillGateway.instance.debugReset();
          InAppWebViewPlatform.instance =
              previousPlatform ?? FakeInAppWebViewPlatform();
        });

        CampusCardBillGateway.instance.debugUrlPreparer = () async => 'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form';

        final controller = await CampusCardBillGateway.instance
            .debugReadyController();
        expect(controller, isNotNull);
        expect(fakePlatform.lastHeadless?.loadedUrls, [
          'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form',
        ]);
        expect(fakePlatform.lastHeadless?.disposed, isFalse);
      },
    );

    test('readies cleanly on WebVPN-proxied FineReport URL', () async {
      final previousPlatform = InAppWebViewPlatform.instance;
      final proxied = WebVpnRoutes.buildProxyUrl(
        'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form',
      );
      final fakePlatform = _HeadlessBillFakePlatform(
        loadSequence: [
          'https://webvpn.zjxu.edu.cn/https/${WebVpnRoutes.hostPrefixes['mobilehall.zjxu.edu.cn']}/mportal/start/ssoLogin.html',
          proxied,
        ],
      );
      InAppWebViewPlatform.instance = fakePlatform;
      CampusCardBillGateway.instance.debugReset();
      addTearDown(() {
        CampusCardBillGateway.instance.debugReset();
        InAppWebViewPlatform.instance =
            previousPlatform ?? FakeInAppWebViewPlatform();
      });

      CampusCardBillGateway.instance.debugUrlPreparer = () async => proxied;

      final controller = await CampusCardBillGateway.instance
          .debugReadyController();
      expect(controller, isNotNull);
      expect(fakePlatform.lastHeadless?.disposed, isFalse);
    });

    test('fails cleanly with auth error and disposes WebView when landing on login page', () async {
      final previousPlatform = InAppWebViewPlatform.instance;
      final fakePlatform = _HeadlessBillFakePlatform(
        loadSequence: const [
          'https://newca.zjxu.edu.cn/cas/login?service=https%3A%2F%2Fmobilehall.zjxu.edu.cn',
        ],
      );
      InAppWebViewPlatform.instance = fakePlatform;
      CampusCardBillGateway.instance.debugReset();
      addTearDown(() {
        CampusCardBillGateway.instance.debugReset();
        InAppWebViewPlatform.instance =
            previousPlatform ?? FakeInAppWebViewPlatform();
      });

      CampusCardBillGateway.instance.debugUrlPreparer = () async => 'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form';

      await expectLater(
        CampusCardBillGateway.instance.debugReadyController(),
        throwsA(isA<CampusCardBillAuthException>()),
      );
      expect(fakePlatform.lastHeadless?.disposed, isTrue);
    });

    test('fails cleanly with gateway error and disposes WebView when landing on error page', () async {
      final previousPlatform = InAppWebViewPlatform.instance;
      final fakePlatform = _HeadlessBillFakePlatform(
        loadSequence: const ['https://mobilehall.zjxu.edu.cn/error.html'],
      );
      InAppWebViewPlatform.instance = fakePlatform;
      CampusCardBillGateway.instance.debugReset();
      addTearDown(() {
        CampusCardBillGateway.instance.debugReset();
        InAppWebViewPlatform.instance =
            previousPlatform ?? FakeInAppWebViewPlatform();
      });

      CampusCardBillGateway.instance.debugUrlPreparer = () async => 'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form';

      await expectLater(
        CampusCardBillGateway.instance.debugReadyController(),
        throwsA(isA<CampusCardBillException>()),
      );
      expect(fakePlatform.lastHeadless?.disposed, isTrue);
    });

    test('same epoch joins initialization and retired work cannot dispose its replacement', () async {
      const url = 'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form';
      final platform = _HeadlessBillFakePlatform(loadSequence: const [url]);
      InAppWebViewPlatform.instance = platform;
      final gateway = CampusCardBillGateway.instance..debugReset();
      final network = CampusNetworkController.instance;
      addTearDown(gateway.debugReset);
      addTearDown(network.debugReset);
      void select(int generation) => network.debugApplySnapshot(
        CampusNetworkSnapshot.fromMap({
          'generation': generation,
          'hasPhysicalNetwork': true,
        }),
        notifyRateLimiter: false,
      );
      select(1);
      final entered = Completer<void>();
      final oldUrl = Completer<String>();
      var prepares = 0;
      gateway.debugUrlPreparer = () {
        if (++prepares == 1) {
          entered.complete();
          return oldUrl.future;
        }
        return Future.value(url);
      };
      final first = gateway.debugReadyController();
      final fail = expectLater(first, throwsA(isA<NetworkEpochChanged>()));
      await entered.future;
      final sameEpoch = gateway.debugReadyController();
      final joinedFailure = expectLater(
        sameEpoch,
        throwsA(isA<NetworkEpochChanged>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(prepares, 1);
      select(2);
      final replacement = await gateway.debugReadyController();
      final current = platform.lastHeadless!;
      oldUrl.complete(url);
      await Future.wait([fail, joinedFailure]);
      expect(current.disposed, isFalse);
      expect(await gateway.debugReadyController(), same(replacement));
      expect(prepares, 2);
    });

    test('account switch invalidates previous FineReport WebView and never reuses A controller for B', () async {
      final fakePlatform = _HeadlessBillFakePlatform(
        loadSequence: const [
          'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form?op=h5&viewlet=xxkj%2Fmobile%2Fykt.frm#/form',
        ],
      );
      InAppWebViewPlatform.instance = fakePlatform;
      CampusCardBillGateway.instance.debugReset();
      CampusCardBillGateway.instance.debugUrlPreparer = () async =>
          'https://mobilehall.zjxu.edu.cn/mportal/start/ssoLogin.html';

      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025000001',
      );
      await CampusCardBillGateway.instance.fetch(
        expectedAccount: '2025000001',
        expectedRevision: UnifiedAuthService.instance.sessionRevision,
        expectedDurableEpoch: 0,
      );
      final firstHeadless = fakePlatform.lastHeadless;
      expect(firstHeadless, isNotNull);
      expect(firstHeadless!.disposed, isFalse);

      // Account B's first request must invalidate A's controller and create a new one
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025000002',
      );
      await CampusCardBillGateway.instance.fetch(
        expectedAccount: '2025000002',
        expectedRevision: UnifiedAuthService.instance.sessionRevision,
        expectedDurableEpoch: 0,
      );
      expect(firstHeadless.disposed, isTrue);
      expect(fakePlatform.lastHeadless, isNot(same(firstHeadless)));
    });
  });
}

class _HeadlessBillFakePlatform extends FakeInAppWebViewPlatform {
  _HeadlessBillFakePlatform({required this.loadSequence})
    : super(cookieMode: FakeCookieManagerMode.inMemory, withController: true);

  final List<String> loadSequence;
  _FakePlatformHeadlessWebView? lastHeadless;

  @override
  PlatformHeadlessInAppWebView createPlatformHeadlessInAppWebView(
    PlatformHeadlessInAppWebViewCreationParams params,
  ) {
    final headless = _FakePlatformHeadlessWebView(params, loadSequence);
    lastHeadless = headless;
    return headless;
  }
}

class _FakePlatformHeadlessWebView extends PlatformHeadlessInAppWebView {
  _FakePlatformHeadlessWebView(super.params, this._loadSequence)
    : super.implementation();

  final List<String> _loadSequence;
  final List<String> loadedUrls = <String>[];
  bool disposed = false;
  late final _FakeBillWebViewController _controller =
      _FakeBillWebViewController(
        PlatformInAppWebViewControllerCreationParams(id: id),
        onLoadUrl: (url) {
          loadedUrls.add(url);
          scheduleMicrotask(() async {
            final wrapped =
                params.controllerFromPlatform?.call(_controller) ?? _controller;
            for (final step in _loadSequence) {
              if (disposed) return;
              params.onLoadStop?.call(wrapped, WebUri(step));
              await Future<void>.delayed(Duration.zero);
            }
          });
        },
      );

  @override
  String get id => 'fake_bill_headless';

  @override
  PlatformInAppWebViewController? get webViewController => _controller;

  @override
  Future<void> run() async {
    final wrapped =
        params.controllerFromPlatform?.call(_controller) ?? _controller;
    params.onWebViewCreated?.call(wrapped);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _FakeBillWebViewController extends FakePlatformInAppWebViewController {
  _FakeBillWebViewController(super.params, {required this.onLoadUrl});

  final void Function(String url) onLoadUrl;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    @Deprecated('Use allowingReadAccessTo instead')
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    onLoadUrl(urlRequest.url?.toString() ?? '');
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    return '{"ok":true,"widgets":{"REPORT0":"{}"}}';
  }
}
