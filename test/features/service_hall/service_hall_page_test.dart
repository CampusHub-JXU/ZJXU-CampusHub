import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/features/service_hall/service_hall_card_records_page.dart';
import 'package:jxu_campus_hub/features/service_hall/service_hall_page.dart';
import 'package:jxu_campus_hub/shared/widgets/unified_auth_protected_webview_page.dart';
import 'package:jxu_campus_hub/shared/widgets/webview_page.dart';

import '../../helpers/fake_inappwebview.dart';

class _HallHistory extends FakePlatformInAppWebViewController {
  _HallHistory(this.index)
    : super(const PlatformInAppWebViewControllerCreationParams(id: 'hall'));

  int index;

  @override
  Future<WebHistory> getCopyBackForwardList() async => WebHistory(
    currentIndex: index,
    list: [
      WebHistoryItem(url: WebUri(ServiceHallPage.homeUrl)),
      WebHistoryItem(url: WebUri('https://job.zjxu.edu.cn/list')),
      WebHistoryItem(url: WebUri('https://job.zjxu.edu.cn/detail')),
    ],
  );

  @override
  Future<void> goBack() async => index--;

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {}
}

Future<_HallHistory> _openHall(WidgetTester tester, int historyIndex) async {
  ServiceHallPage.debugPrepareEntryOverride = () async =>
      ServiceHallPage.homeUrl;
  UnifiedAuthService.instance.debugSetSession(active: true, account: '2024001');
  UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
    _,
  ) async {};
  final router = GoRouter(
    initialLocation: '/directory',
    routes: [
      GoRoute(path: '/directory', builder: (_, _) => const Text('入口列表')),
      GoRoute(path: '/', name: 'home', builder: (_, _) => const Text('App 首页')),
      GoRoute(path: '/hall', builder: (_, _) => const ServiceHallPage()),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  unawaited(router.push<void>('/hall'));
  await tester.pumpAndSettle();
  final history = _HallHistory(historyIndex);
  boundInAppWebViewParams(tester).onWebViewCreated!(
    InAppWebViewController.fromPlatform(platform: history),
  );
  await tester.pump();
  return history;
}

class _RegistrationController extends FakePlatformInAppWebViewController {
  _RegistrationController()
    : super(const PlatformInAppWebViewControllerCreationParams(id: 'register'));

  WebUri? loaded;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    @Deprecated('Use allowingReadAccessTo instead')
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    loaded = urlRequest.url;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  tearDown(() {
    UnifiedAuthService.instance.debugReset();
    CasAuthBroker.debugGetResourceOverride = null;
    ServiceHallPage.debugPrepareEntryOverride = null;
    ServiceHallCardRecordsPage.debugPrepareEntryOverride = null;
  });

  test('uses the expected service hall protected webview configuration', () {
    expect(ServiceHallPage.titleText, '服务大厅');
    expect(
      ServiceHallPage.homeUrl,
      'https://mobilehall.zjxu.edu.cn/mportal/start/index.html#/business/ydd/portal/home',
    );
    // PRD 0.7.0 §27 审计：服务大厅 SPA 自身跳的 CAS service 就是 ydd 通道。
    expect(
      CasService.ydd.serviceUrl,
      'https://newca.zjxu.edu.cn/casClient/login/ydd',
    );
    expect(ServiceHallPage.authLoginDescription, contains('统一认证'));
  });

  test('网页返回跳过直连与 WebVPN 大厅的 openSsoLogin 中转页', () {
    for (final prefix in [
      'https://mobilehall.zjxu.edu.cn',
      'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421fdf8529e2e206e446b1cc7a99c406d3693',
    ]) {
      final page = '$prefix/mportal/start/index.html';
      final bridge = '$page#/system/openSsoLogin/example?service=sample';
      final home = '$page#/business/ydd/portal/home';
      expect(resolveWebViewBackStepOffset([bridge, home], 1), isNull);
      expect(
        resolveWebViewBackStepOffset([home, bridge, '$page#/detail'], 2),
        -2,
      );
    }
  });

  testWidgets('does not render open in wechat button in app bar', (
    tester,
  ) async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    UnifiedAuthService.instance.debugSessionMetadataLoader = () async =>
        '2024001';
    UnifiedAuthService.instance.debugSessionValidator = (_) async => true;
    ServiceHallPage.debugPrepareEntryOverride = () async =>
        ServiceHallPage.homeUrl;
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      _,
    ) async {};

    await tester.pumpWidget(const MaterialApp(home: ServiceHallPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byTooltip('在微信中打开'), findsNothing);
    expect(
      tester
          .widget<UnifiedAuthProtectedWebViewPage>(
            find.byType(UnifiedAuthProtectedWebViewPage),
          )
          .onNavigationRequest,
      isNotNull,
    );
  });

  testWidgets('服务大厅系统返回先退一张网页，紧接着再返回直达 App 首页', (tester) async {
    final history = await _openHall(tester, 2);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(history.index, 1);
    expect(find.byType(ServiceHallPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('App 首页'), findsOneWidget);
    expect(history.index, 1);
  });

  for (final index in [0, 2]) {
    testWidgets('服务大厅网页历史在第 $index 层时点 Home 直达 App 首页', (tester) async {
      final history = await _openHall(tester, index);
      await tester.tap(find.byTooltip('回到首页'));
      await tester.pumpAndSettle();
      expect(find.text('App 首页'), findsOneWidget);
      expect(history.index, index);
    });
  }

  testWidgets('服务大厅没有网页历史时单次返回上一层 App 页面', (tester) async {
    await _openHall(tester, 0);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('入口列表'), findsOneWidget);
  });

  testWidgets('服务大厅没有网页历史时连续两次系统返回直达 App 首页', (tester) async {
    await _openHall(tester, 0);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('App 首页'), findsOneWidget);
  });

  testWidgets('only the unreachable card records entry offers the bill', (
    tester,
  ) async {
    ServiceHallPage.debugPrepareEntryOverride = () async =>
        ServiceHallPage.homeUrl;
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    UnifiedAuthService.instance.debugSessionMetadataLoader = () async =>
        '2024001';
    await tester.pumpWidget(const MaterialApp(home: ServiceHallPage()));
    final onFailure = tester
        .widget<UnifiedAuthProtectedWebViewPage>(
          find.byType(UnifiedAuthProtectedWebViewPage),
        )
        .onMainFrameLoadFailure!;
    Future<bool> timeout(String url) => onFailure(
      WebViewMainFrameLoadFailure(
        url: url,
        method: 'GET',
        isForMainFrame: true,
        type: WebResourceErrorType.TIMEOUT,
      ),
    );
    expect(await timeout(ServiceHallPage.homeUrl), isFalse);
    expect(await timeout('http://ecard.zjxu.edu.cn:8013/other.aspx'), isFalse);
    expect(await timeout('http://ecard.zjxu.edu.cn:8013/login.aspx'), isTrue);
    await tester.pump();
    expect(find.text('打开校园卡账单'), findsOneWidget);
    await tester.tap(find.text('重新进入服务大厅'));
    await tester.pump();
    expect(find.byType(UnifiedAuthProtectedWebViewPage), findsOneWidget);
  });

  test('recognizes the card records origin for navigation interception', () {
    expect(
      ServiceHallCardRecordsPage.isCardRecordsUri(
        Uri.parse('http://ecard.zjxu.edu.cn:8013/login.aspx?page=bill'),
      ),
      isTrue,
    );
    expect(
      ServiceHallCardRecordsPage.isCardRecordsUri(
        Uri.parse('https://ecard.zjxu.edu.cn:8013/login.aspx'),
      ),
      isFalse,
    );
    expect(
      ServiceHallCardRecordsPage.isCardRecordsUri(
        Uri.parse('http://ecard.zjxu.edu.cn/login.aspx'),
      ),
      isFalse,
    );
    expect(
      ServiceHallCardRecordsPage.isCardRecordsUri(
        Uri.parse('http://user@ecard.zjxu.edu.cn:8013/login.aspx'),
      ),
      isFalse,
    );
  });

  test('一卡通服务大厅子页面按 page 参数生成准确标题', () {
    expect(
      ServiceHallCardRecordsPage.titleForUri(
        Uri.parse(ServiceHallCardRecordsPage.defaultUrl),
      ),
      '校园卡消费记录',
    );
    expect(
      ServiceHallCardRecordsPage.titleForUri(
        Uri.parse(ServiceHallCardRecordsPage.reportLossUrl),
      ),
      '校园卡挂失解挂',
    );
    expect(
      ServiceHallCardRecordsPage.titleForUri(
        Uri.parse(ServiceHallCardRecordsPage.lostFoundUrl),
      ),
      '校园卡拾遗',
    );
    expect(
      ServiceHallCardRecordsPage.routeExtraForUri(
        Uri.parse(ServiceHallCardRecordsPage.reportLossUrl),
      ),
      {'url': ServiceHallCardRecordsPage.reportLossUrl, 'title': '校园卡挂失解挂'},
    );
  });

  testWidgets('挂失解挂准备失败时展示对应标题与返回动作', (tester) async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    ServiceHallCardRecordsPage.debugPrepareEntryOverride = (
      _, {
      required forceWebVpn,
    }) async => throw StateError('unavailable');
    await tester.pumpWidget(
      const MaterialApp(
        home: ServiceHallCardRecordsPage(
          url: ServiceHallCardRecordsPage.reportLossUrl,
          title: ServiceHallCardRecordsPage.reportLossTitleText,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('校园卡挂失解挂暂时无法连接'), findsOneWidget);
    expect(find.text('返回上一页'), findsOneWidget);
    expect(find.text('打开校园卡账单'), findsNothing);
  });

  testWidgets('注册系统回调只在原主机和路径上升级到 HTTPS', (tester) async {
    ServiceHallPage.debugPrepareEntryOverride = () async =>
        ServiceHallPage.homeUrl;
    await tester.pumpWidget(const MaterialApp(home: ServiceHallPage()));
    final handle = tester
        .widget<UnifiedAuthProtectedWebViewPage>(
          find.byType(UnifiedAuthProtectedWebViewPage),
        )
        .onNavigationRequest!;
    final platform = _RegistrationController();
    final controller = InAppWebViewController.fromPlatform(platform: platform);
    final uri = Uri.parse(
      'http://xyk.zjxu.edu.cn/api/cas_wap_login_back?ticket=test',
    );
    expect(await handle(controller, uri), NavigationActionPolicy.CANCEL);
    expect(platform.loaded?.uriValue, uri.replace(scheme: 'https', port: 443));
    expect(await handle(controller, uri.replace(path: '/other')), isNull);
  });

  testWidgets('消费记录准备失败后仍可打开校园卡账单', (tester) async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    ServiceHallCardRecordsPage.debugPrepareEntryOverride = (
      _, {
      required forceWebVpn,
    }) async => throw StateError('unavailable');
    await tester.pumpWidget(
      const MaterialApp(
        home: ServiceHallCardRecordsPage(
          url: ServiceHallCardRecordsPage.defaultUrl,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('打开校园卡账单'), findsOneWidget);
  });

  testWidgets(
    'card records page retries via the gateway once, then falls back',
    (tester) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2024001',
      );
      UnifiedAuthService.instance.debugSessionMetadataLoader = () async =>
          '2024001';
      UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
        _,
      ) async {};
      final prepared = <bool>[];
      ServiceHallCardRecordsPage.debugPrepareEntryOverride =
          (url, {required forceWebVpn}) async {
            prepared.add(forceWebVpn);
            return forceWebVpn
                ? 'https://webvpn.zjxu.edu.cn/http-8013/segment/login.aspx?page=bill'
                : url;
          };

      await tester.pumpWidget(
        const MaterialApp(
          home: ServiceHallCardRecordsPage(
            url: ServiceHallCardRecordsPage.defaultUrl,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(prepared, [false]);

      final onFailure = tester
          .widget<UnifiedAuthProtectedWebViewPage>(
            find.byType(UnifiedAuthProtectedWebViewPage),
          )
          .onMainFrameLoadFailure!;
      Future<bool> fail(WebResourceErrorType type) => onFailure(
        WebViewMainFrameLoadFailure(
          url: ServiceHallCardRecordsPage.defaultUrl,
          method: 'GET',
          isForMainFrame: true,
          type: type,
        ),
      );

      expect(await fail(WebResourceErrorType.TIMEOUT), isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(prepared, [false, true]);

      expect(await fail(WebResourceErrorType.CANNOT_CONNECT_TO_HOST), isTrue);
      await tester.pump();
      expect(find.text('打开校园卡账单'), findsOneWidget);
    },
  );
}
