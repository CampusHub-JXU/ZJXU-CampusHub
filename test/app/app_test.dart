import 'package:prism_ui/campus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jxu_campus_hub/app/app.dart';
import 'package:jxu_campus_hub/core/auth/auth_expiry_notifier.dart';
import 'package:jxu_campus_hub/core/network/proxy_mode.dart';
import 'package:jxu_campus_hub/core/telemetry/dau_telemetry_service.dart';
import 'package:jxu_campus_hub/core/theme/app_preferences_controller.dart';
import 'package:jxu_campus_hub/features/welcome/welcome_page.dart';

import '../helpers/test_setup.dart';

const startupProxyWarningText =
    '检测到系统代理或 VPN/TUN；若校务功能异常，请排除本 App 或将 *.zjxu.edu.cn 设为 DIRECT';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GoRouter router;

  setUp(() async {
    await resetTestEnvironment();
    DauTelemetryService.instance.debugReset();
    debugSystemProxyLookup = null;
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) {
            return const Scaffold(body: Center(child: Text('首页内容')));
          },
        ),
      ],
    );
  });

  tearDown(() {
    router.dispose();
    debugSystemProxyLookup = null;
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    SystemProxyDetector? systemProxyDetector,
    ConnectivityChecker? connectivityChecker,
    Duration startupProxyWarningDuration = const Duration(milliseconds: 200),
    Future<void> Function(NavigatorState rootNavigator)? welcomeGate,
    AuthExpiryAction? onAuthExpiryAction,
  }) async {
    await tester.pumpWidget(
      JXUCampusHubApp(
        routerConfig: router,
        systemProxyDetector: systemProxyDetector ?? detectSystemProxy,
        connectivityChecker:
            connectivityChecker ?? () async => const [ConnectivityResult.wifi],
        startupProxyWarningDuration: startupProxyWarningDuration,
        welcomeGate: welcomeGate,
        onAuthExpiryAction: onAuthExpiryAction,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('路由内继承纯黑表面和应用、系统两种减动效设置', (tester) async {
    final prefs = AppPreferencesController.instance;
    addTearDown(prefs.debugReset);
    await pumpApp(
      tester,
      welcomeGate: (_) async {},
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          null,
    );
    BuildContext page() => tester.element(find.text('首页内容'));
    expect(CampusMotion.reduced(page()), isFalse);
    await prefs.setThemeMode(AppThemePreference.dark);
    await prefs.setPureBlack(true);
    await prefs.setReduceMotion(true);
    await tester.pumpAndSettle();
    expect(Theme.of(page()).extension<CampusThemeData>()?.canvas, Colors.black);
    expect(MediaQuery.disableAnimationsOf(page()), isTrue);
    expect(CampusMotion.reduced(page()), isTrue);
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    await prefs.setReduceMotion(false);
    await tester.pumpAndSettle();
    expect(CampusMotion.reduced(page()), isTrue);
    dispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pumpAndSettle();
    expect(CampusMotion.reduced(page()), isFalse);
  });

  testWidgets('does not show startup proxy warning when proxy and vpn absent', (
    tester,
  ) async {
    await pumpApp(
      tester,
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          null,
    );

    expect(find.text(startupProxyWarningText), findsNothing);
    expect(find.text('首页内容'), findsOneWidget);
  });

  testWidgets('首启未写 welcome_completed 时弹出欢迎向导', (tester) async {
    await pumpApp(
      tester,
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          null,
    );
    await tester.pumpAndSettle();

    expect(find.byType(WelcomePage), findsOneWidget);
    // 首屏标题随引导页改版更新；断言首屏真实文案而非历史占位文案。
    expect(find.text('欢迎使用嘉兴大学'), findsOneWidget);

    await tester.tap(find.text('暂不设置'));
    await tester.pumpAndSettle();
    expect(find.byType(WelcomePage), findsNothing);
    expect(find.text('首页内容'), findsOneWidget);
  });

  testWidgets('已读当前迎新修订号时不再弹出欢迎向导', (tester) async {
    SharedPreferences.setMockInitialValues({
      'welcome_completed': true,
      welcomeSeenRevisionPrefsKey: WelcomeFlow.currentRevision,
    });
    await pumpApp(
      tester,
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          null,
    );

    expect(find.byType(WelcomePage), findsNothing);
    expect(find.text('首页内容'), findsOneWidget);
  });

  testWidgets('老版本已看过迎新但未看过新版修订号时弹出版本更新引导并可关闭统计', (tester) async {
    SharedPreferences.setMockInitialValues({'welcome_completed': true});
    await pumpApp(
      tester,
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          null,
    );
    await tester.pumpAndSettle();

    expect(find.byType(WelcomePage), findsOneWidget);
    expect(find.text('欢迎来到新版 CampusHub'), findsOneWidget);
    expect(find.text('匿名活跃统计'), findsOneWidget);

    expect(DauTelemetryService.instance.enabled, isTrue);
    await tester.tap(find.byKey(const Key('welcome_dau_telemetry_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续使用'));
    await tester.pumpAndSettle();

    expect(find.byType(WelcomePage), findsNothing);
    expect(DauTelemetryService.instance.enabled, isFalse);
    expect(await WelcomeFlow.resolveMode(), isNull);
  });

  testWidgets('shows startup proxy warning for detected system proxy', (
    tester,
  ) async {
    await pumpApp(
      tester,
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          'PROXY 127.0.0.1:8888',
    );

    expect(find.text(startupProxyWarningText), findsOneWidget);
    expect(find.text('首页内容'), findsOneWidget);
    expect(find.text('退出'), findsNothing);
  });

  testWidgets('shows startup proxy warning for vpn environment', (
    tester,
  ) async {
    await pumpApp(
      tester,
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          null,
      connectivityChecker: () async => const [ConnectivityResult.vpn],
    );

    expect(find.text(startupProxyWarningText), findsOneWidget);
  });

  testWidgets(
    'shows startup proxy warning once when proxy and vpn both detected',
    (tester) async {
      await pumpApp(
        tester,
        systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
            'PROXY 127.0.0.1:8888',
        connectivityChecker: () async => const [
          ConnectivityResult.vpn,
          ConnectivityResult.wifi,
        ],
      );

      expect(find.text(startupProxyWarningText), findsOneWidget);
    },
  );

  testWidgets(
    'does not show startup proxy warning again after rebuild in same launch',
    (tester) async {
      var shownCount = 0;
      final app = JXUCampusHubApp(
        routerConfig: router,
        systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
            'PROXY 127.0.0.1:8888',
        connectivityChecker: () async => const [ConnectivityResult.wifi],
        startupProxyWarningDuration: const Duration(milliseconds: 200),
        onStartupProxyWarningShown: () {
          shownCount += 1;
        },
        // 本例专注 SnackBar 去重，关掉欢迎闸门避免全屏页盖住被测首页。
        welcomeGate: (_) async {},
      );

      await tester.pumpWidget(app);
      await tester.pump();
      await tester.pump();

      expect(find.text(startupProxyWarningText), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(shownCount, 1);

      await tester.pumpWidget(app);
      await tester.pump();
      await tester.pump();

      expect(find.text('首页内容'), findsOneWidget);
      expect(shownCount, 1);
    },
  );

  testWidgets('登录失效提示可直接打开登录动作并在恢复后自动收起', (tester) async {
    AuthExpiryNotice? handled;
    await pumpApp(
      tester,
      systemProxyDetector: ({testUrl = 'https://newca.zjxu.edu.cn/'}) async =>
          null,
      welcomeGate: (_) async {},
      onAuthExpiryAction: (context, notice) async {
        handled = notice;
      },
    );

    AuthExpiryNotifier.instance.notice.value = AuthExpiryNotice(
      domain: AuthExpiryDomain.unified,
      account: 'fixture-account',
      message: '统一认证登录已过期，请重新登录',
      occurredAt: DateTime(2026, 12, 22),
    );
    await tester.pumpAndSettle();
    expect(find.text('统一认证登录已过期，请重新登录'), findsOneWidget);

    await tester.tap(find.text('去登录'));
    await tester.pumpAndSettle();
    expect(handled?.domain, AuthExpiryDomain.unified);

    AuthExpiryNotifier.instance.notice.value = AuthExpiryNotice(
      domain: AuthExpiryDomain.unified,
      account: 'fixture-account',
      message: '统一认证登录已过期，请重新登录',
      occurredAt: DateTime(2026, 12, 22),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('统一认证登录已过期，请重新登录'), findsOneWidget);

    AuthExpiryNotifier.instance.notice.value = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('统一认证登录已过期，请重新登录'), findsNothing);
  });
}
