import 'package:prism_ui/campus.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/connect_mode_resolver.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/maintenance_window.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';
import 'package:jxu_campus_hub/features/library/library_login_help.dart';
import 'package:jxu_campus_hub/features/library/library_page.dart';
import 'package:jxu_campus_hub/features/library/library_session.dart';
import 'package:jxu_campus_hub/shared/widgets/unified_auth_protected_webview_page.dart';
import 'package:jxu_campus_hub/shared/widgets/webview_page.dart';

import '../../helpers/test_setup.dart';
import '../../helpers/fake_inappwebview.dart';

/// prepare 现在返回 WebVPN 代理后的站点根（ssoFromDingDing 只当 CAS
/// service，不再是 WebView 入口）。
String get _proxiedSiteRoot =>
    WebVpnCompat.instance.buildProxyUrl(LibraryPage.libraryUrl);

/// 旧入口：代理后的 ssoFromDingDing，WebView 不得再打开它。
String get _proxiedSsoEntry =>
    WebVpnCompat.instance.buildProxyUrl(CasService.librarySso.serviceUrl);

/// 网关登录页请求探针：把 `realUri` 改写成非登录路径，模拟已认证门户。
class _WebVpnPortalAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    options.path = 'https://webvpn.zjxu.edu.cn/user/index';
    return ResponseBody.fromString(
      '<html><body>webvpn portal</body></html>',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// 读取当前 WebViewPage 实际绑定到平台层的导航回调。
PlatformInAppWebViewWidgetCreationParams _boundParams(WidgetTester tester) =>
    boundInAppWebViewParams(tester);

InAppWebViewController _testController() {
  return InAppWebViewController.fromPlatformCreationParams(
    params: const PlatformInAppWebViewControllerCreationParams(
      id: 'library-cas-navigation-test',
    ),
  );
}

NavigationAction _navigationAction(String url) {
  return NavigationAction(
    request: URLRequest(url: WebUri(url)),
    isForMainFrame: true,
  );
}

/// 模拟平台层真实回调：WebViewPage.shouldOverrideUrlLoading → 受保护页包装。
Future<NavigationActionPolicy?> _invokeShouldOverrideUrlLoading(
  WidgetTester tester,
  String url,
) {
  final callback = _boundParams(tester).shouldOverrideUrlLoading;
  expect(
    callback,
    isNotNull,
    reason: 'WebViewPage 必须把 shouldOverrideUrlLoading 绑定到平台层',
  );
  return callback!(_testController(), _navigationAction(url));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform(
      cookieMode: FakeCookieManagerMode.inMemory,
      withController: true,
    );
  });

  setUp(() {
    LibraryPage.debugPrepareEntryOverride = null;
    debugMaintenanceNowOverride = () => DateTime(2026, 11, 15, 10, 0);
  });

  tearDown(() {
    debugMaintenanceNowOverride = null;
    LibraryPage.debugPrepareEntryOverride = null;
    CasAuthBroker.debugGetResourceOverride = null;
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = null;
    UnifiedAuthService.instance.debugReset();
  });

  testWidgets('公开门户无需统一认证即可打开，并保留读者服务入口', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LibraryPortalPage()));
    final page = tester.widget<WebViewPage>(find.byType(WebViewPage));
    expect(page.url, 'https://lib.zjxu.edu.cn/');
    expect(page.onLoadStop, isNotNull);
    expect(find.byTooltip('读者服务（WebVPN）'), findsOneWidget);
    expect(find.byTooltip('我的借阅'), findsOneWidget);
  });

  for (final path in ['/http/example/cas/login', '/', '/m/portal']) {
    testWidgets('官网跳到 WebVPN $path 时直接走图书馆官网 WebVPN 代理', (tester) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: 'test',
      );
      final proxiedPortal = WebVpnCompat.instance.buildProxyUrl(
        LibraryPortalPage.portalUrl,
      );
      expect(proxiedPortal, startsWith('https://webvpn.zjxu.edu.cn/https/'));
      LibraryPortalPage.debugPreparePortalOverride = () async => proxiedPortal;
      addTearDown(() => LibraryPortalPage.debugPreparePortalOverride = null);
      await tester.pumpWidget(const MaterialApp(home: LibraryPortalPage()));
      final policy = await _invokeShouldOverrideUrlLoading(
        tester,
        'https://webvpn.zjxu.edu.cn$path',
      );
      expect(policy, NavigationActionPolicy.CANCEL);
      await tester.pumpAndSettle();
      expect(find.byType(UnifiedAuthProtectedWebViewPage), findsOneWidget);
      expect(
        tester.widget<WebViewPage>(find.byType(WebViewPage)).url,
        proxiedPortal,
      );
    });
  }

  testWidgets('读者服务不可用时保留会话并提示官网仍可浏览', (tester) async {
    UnifiedAuthService.instance.debugSetSession(active: true, account: 'test');
    LibraryPage.debugPrepareEntryOverride = () async => throw StateError('502');
    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pump();
    expect(find.textContaining('返回可浏览图书馆官网'), findsOneWidget);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
  });

  testWidgets('library page uses dedicated unified auth entry', (tester) async {
    LibraryPage.debugPrepareEntryOverride = () async => _proxiedSiteRoot;
    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));

    final page = tester.widget<UnifiedAuthProtectedWebViewPage>(
      find.byType(UnifiedAuthProtectedWebViewPage),
    );

    expect(page.title, '图书馆');
    expect(page.url, 'https://libapp.zjxu.edu.cn/');
    expect(page.serviceUrl, CasService.webVpnGateway.serviceUrl);
    // 文案在「已登录 / 未登录」两态都对：只说统一认证是网关前提，不声称已通过。
    expect(page.loginDescription, LibraryPage.authLoginDescription);
    expect(page.loginDescription, contains('单独登录'));
    expect(page.prepareAuthenticatedUrl, isNotNull);
    // prepare 已确认过主会话，业务 bounce 不得再清全局统一认证会话。
    expect(page.preserveSessionOnAuthBounce, isTrue);
    expect(page.onNavigationRequest, isNotNull);
    expect(page.showWebViewBottomBackButton, isTrue);
    // 关闭钉钉模拟：CAS oauth/forward 不再被注入的 dd mock 劫持。
    expect(page.emulateDingTalkEnvironment, isFalse);
  });

  testWidgets('图书馆 WebView 打开代理站点根且不启用任何快速填充', (tester) async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    LibraryPage.debugPrepareEntryOverride = () async => _proxiedSiteRoot;
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      _,
    ) async {};

    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final webView = tester.widget<WebViewPage>(find.byType(WebViewPage));
    // 入口是 WebVPN 代理后的站点根：ssoFromDingDing 在 WebView 里会死循环
    // （CAS oauth/forward 的钉钉 OAuth 永远走不完），不得作为入口。
    expect(webView.url, _proxiedSiteRoot);
    expect(webView.url, isNot(_proxiedSsoEntry));
    // 不提供「一卡通快速填充」，也不模拟钉钉环境。
    expect(webView.enableLoginQuickFill, isFalse);
    expect(webView.emulateDingTalkEnvironment, isFalse);
  });

  testWidgets('CAS 登录页导航被取消，WebView 不渲染 CAS H5/快速填充', (tester) async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    LibraryPage.debugPrepareEntryOverride = () async => _proxiedSiteRoot;
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      _,
    ) async {};

    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pumpAndSettle();
    expect(find.byType(WebViewPage), findsOneWidget);

    final policy = await _invokeShouldOverrideUrlLoading(
      tester,
      'https://newca.zjxu.edu.cn/cas/login?service='
      'https%3A%2F%2Flibapp.zjxu.edu.cn%2FInfo%2FThirdparty%2FssoFromDingDing',
    );
    expect(policy, NavigationActionPolicy.CANCEL);
    await tester.pumpAndSettle();

    // CAS 登录 H5 绝不挂进图书馆 WebView；页面全程没有任何快速填充入口。
    expect(find.byType(InAppWebView), findsOneWidget);
    final state = tester.state<UnifiedAuthProtectedWebViewPageState>(
      find.byType(UnifiedAuthProtectedWebViewPage),
    );
    expect(state.debugWebViewUrl, _proxiedSiteRoot);
    expect(state.debugWebViewUrl, isNot(_proxiedSsoEntry));
    expect(state.debugWebViewUrl, isNot(contains('/cas/login')));
    expect(find.text('一键填充'), findsNothing);
    expect(find.text('一卡通快速填充'), findsNothing);
    expect(find.text('教务快速填充'), findsNothing);
  });

  testWidgets('prepare 完成前不挂 WebView，成功后打开业务入口', (tester) async {
    final pending = Completer<String>();
    LibraryPage.debugPrepareEntryOverride = () => pending.future;

    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pump();

    // 认证准备没有结果前只显示加载态，绝不先挂 CAS/业务 WebView。
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(InAppWebView), findsNothing);
    expect(find.byType(WebViewPage), findsNothing);

    pending.complete(_proxiedSiteRoot);
    await tester.pump();
    await tester.pump();

    final webView = tester.widget<WebViewPage>(find.byType(WebViewPage));
    expect(webView.url, _proxiedSiteRoot);
    expect(webView.url, isNot(_proxiedSsoEntry));
    expect(webView.enableLoginQuickFill, isFalse);
  });

  testWidgets('prepare 明确失效停在原生认证视图，不挂 CAS H5/快速填充', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedAuthProtectedWebViewPage(
          title: '图书馆',
          url: LibraryPage.libraryUrl,
          serviceUrl: CasService.librarySso.serviceUrl,
          loginDescription: LibraryPage.authLoginDescription,
          preserveSessionOnAuthBounce: true,
          autoPromptLogin: false,
          prepareAuthenticatedUrl: () async =>
              throw const CasAuthExpiredException(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('需要统一认证后继续'), findsOneWidget);
    // 文案条件化：不写「已通过统一认证」，只讲统一认证是网关前提。
    expect(find.text(LibraryPage.authLoginDescription), findsOneWidget);
    expect(find.textContaining('已通过'), findsNothing);
    expect(find.byType(InAppWebView), findsNothing);
    expect(find.byType(WebViewPage), findsNothing);
    expect(find.text('一键填充'), findsNothing);
    expect(find.text('一卡通快速填充'), findsNothing);
    expect(find.text('教务快速填充'), findsNothing);
  });

  testWidgets('prepare 网络未知给重试错误页，不挂 CAS H5', (tester) async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedAuthProtectedWebViewPage(
          title: '图书馆',
          url: LibraryPage.libraryUrl,
          serviceUrl: CasService.librarySso.serviceUrl,
          preserveSessionOnAuthBounce: true,
          autoPromptLogin: false,
          prepareAuthenticatedUrl: () async =>
              throw TimeoutException('图书馆认证暂时无法连接'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('暂时无法连接服务，请切换网络后重试'), findsOneWidget);
    expect(find.byType(InAppWebView), findsNothing);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
  });

  testWidgets('图书馆业务 CAS bounce 有界且保留全局会话', (tester) async {
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      _,
    ) async {};
    var prepareCalls = 0;
    LibraryPage.debugPrepareEntryOverride = () async {
      prepareCalls++;
      return _proxiedSiteRoot;
    };

    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pump();
    await tester.pump();
    expect(find.byType(WebViewPage), findsOneWidget);
    expect(prepareCalls, 1);

    const casLoginUrl =
        'https://newca.zjxu.edu.cn/cas/login?service='
        'https%3A%2F%2Flibapp.zjxu.edu.cn%2FInfo%2FThirdparty%2FssoFromDingDing';

    expect(
      await _invokeShouldOverrideUrlLoading(tester, casLoginUrl),
      NavigationActionPolicy.CANCEL,
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    // 第一次 bounce：重跑 prepare 后仍以业务入口恢复，不清全局会话。
    expect(prepareCalls, 2);
    expect(find.byType(WebViewPage), findsOneWidget);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);

    expect(
      await _invokeShouldOverrideUrlLoading(tester, casLoginUrl),
      NavigationActionPolicy.CANCEL,
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    // 第二次 bounce 有界终止：不再 prepare、不挂 CAS、不改全局会话。
    expect(prepareCalls, 2);
    expect(find.byType(WebViewPage), findsNothing);
    expect(find.byType(InAppWebView), findsNothing);
    expect(find.text('需要统一认证后继续'), findsOneWidget);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
  });

  test('图书馆登录文案条件化：讲清网关前提与独立登录，不声称已通过统一认证', () {
    final description = LibraryPage.authLoginDescription;
    // 同一段文案既出现在已登录时的说明，也出现在未登录的原生 AuthRequired 兜底，
    // 因此只能讲「统一认证是打开网关的前提」，不能写「已通过统一认证」这类只在
    // 一种状态成立的话。
    expect(description, contains('统一认证'));
    expect(description, contains('WebVPN'));
    expect(description, contains('单独登录'));
    expect(description, isNot(contains('已通过')));
    // 说明弹层与页面文案同一口径：图书馆网页可能仍需它自己的卡证凭据。
    expect(LibraryLoginHelp.summary, contains('一卡通号和图书馆卡证密码'));
    expect(LibraryLoginHelp.summary, contains('密码问题请咨询图书馆'));
  });

  testWidgets('已认证图书馆页提供非阻塞「图书馆登录说明」并保留我的借阅入口', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(500, 1200);
    addTearDown(tester.view.reset);

    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      _,
    ) async {};
    var prepareCalls = 0;
    LibraryPage.debugPrepareEntryOverride = () async {
      prepareCalls++;
      return _proxiedSiteRoot;
    };

    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 真实受保护页（fake WebView）已进入业务 WebView，两个既/新增入口都在。
    expect(find.byType(WebViewPage), findsOneWidget);
    expect(find.byTooltip('图书馆登录说明'), findsOneWidget);
    expect(find.byTooltip('我的借阅'), findsOneWidget);
    // 非首次强制：说明默认收起，用户主动点开才出现。
    expect(find.text(LibraryLoginHelp.summary), findsNothing);
    expect(find.text('知道了'), findsNothing);

    final tokenBefore = LibrarySession.instance.accessToken;

    await tester.tap(find.byTooltip('图书馆登录说明'));
    await tester.pumpAndSettle();

    expect(find.text(LibraryLoginHelp.title), findsOneWidget);
    expect(find.text(LibraryLoginHelp.summary), findsOneWidget);
    expect(find.text(LibraryLoginHelp.notFailureHint), findsOneWidget);
    // 「知道了」按钮满足 48 最小点按高度。
    expect(
      tester.getSize(find.widgetWithText(CampusButton, '知道了')).height,
      greaterThanOrEqualTo(48),
    );

    // 点遮罩关闭。
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text(LibraryLoginHelp.summary), findsNothing);

    // 打开 / 关闭说明不重跑网络准备、不改全局会话、不动令牌、不弹快速填充。
    expect(prepareCalls, 1);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
    expect(LibrarySession.instance.accessToken, tokenBefore);
    expect(find.byType(WebViewPage), findsOneWidget);
    expect(find.text('一键填充'), findsNothing);
  });

  testWidgets('说明弹层可用返回键关闭，且不触发认证准备', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(500, 1200);
    addTearDown(tester.view.reset);

    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2024001',
    );
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      _,
    ) async {};
    var prepareCalls = 0;
    LibraryPage.debugPrepareEntryOverride = () async {
      prepareCalls++;
      return _proxiedSiteRoot;
    };

    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byTooltip('图书馆登录说明'));
    await tester.pumpAndSettle();
    expect(find.text(LibraryLoginHelp.title), findsOneWidget);

    // 返回键关闭弹层（系统返回）。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(LibraryLoginHelp.summary), findsNothing);
    expect(prepareCalls, 1);
    expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
  });

  testWidgets('未登录图书馆页停在原生认证视图并用条件化文案', (tester) async {
    LibraryPage.debugPrepareEntryOverride = () async =>
        throw const CasAuthExpiredException();

    await tester.pumpWidget(const MaterialApp(home: LibraryPage()));
    await tester.pump();

    // 原生认证视图（真实 LibraryPage 通过 fake 平台渲染），不挂 CAS H5。
    // 只泵两帧：认证兜底态已就绪，自动登录弹窗尚未构建（避免测试里发起
    // 真实验证码网络请求）。
    expect(find.byType(WebViewPage), findsNothing);
    expect(find.byType(InAppWebView), findsNothing);
    expect(find.text('需要统一认证后继续'), findsOneWidget);
    expect(find.text(LibraryPage.authLoginDescription), findsOneWidget);
    expect(find.textContaining('已通过'), findsNothing);
    // 说明入口在原生兜底态也可用（appBarActions 同样渲染在认证视图上）。
    expect(find.byTooltip('图书馆登录说明'), findsOneWidget);
    expect(find.byTooltip('我的借阅'), findsOneWidget);
  });

  group('prepareEntry 认证链路', () {
    late Directory cookies;

    setUp(() async {
      await resetTestEnvironment();
      cookies = await Directory.systemTemp.createTemp('library_entry_');
      DioClient.instance.debugCookieDirectoryPathProvider = (folder) async =>
          '${cookies.path}/$folder/';
      await DioClient.instance.ensureInitialized();
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2024001',
      );
      ConnectModeResolver.instance.directReachabilityChecker = () async => true;
      ConnectModeResolver.instance.targetDirectReachabilityChecker = (
        _,
      ) async => true;
      ConnectModeResolver.instance.webVpnReachabilityChecker = () async => true;
    });

    tearDown(() async {
      await cookies.delete(recursive: true);
    });

    test('复用注册 CAS service，预热业务会话并在进入 WebView 前同步 Cookie', () async {
      final validatedServices = <String>[];
      UnifiedAuthService.instance.debugSessionValidator = (url) async {
        validatedServices.add(url);
        return true;
      };
      DioClient.instance.unifiedAuthDio.httpClientAdapter =
          _WebVpnPortalAdapter();
      final synced = <String>[];
      UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride =
          (url) async {
            synced.add(url);
          };
      var libraryResourceCalls = 0;
      var libraryServiceCalls = 0;
      CasAuthBroker.debugGetResourceOverride =
          (
            url, {
            dio,
            needsLogin,
            cancelToken,
            Duration? timeout,
            deadline,
          }) async {
            if (url == CasService.librarySso.serviceUrl) {
              libraryServiceCalls++;
            } else if (url != CasService.webVpnGateway.serviceUrl) {
              libraryResourceCalls++;
            }
            return Response<List<int>>(
              data: utf8.encode('<html></html>'),
              requestOptions: RequestOptions(path: url),
              statusCode: 200,
            );
          };

      final url = await LibraryPage.prepareEntry();

      // CasSession 校验的是注册 service，不是站点资源 URL。
      expect(
        validatedServices,
        isNot(contains(CasService.librarySso.serviceUrl)),
      );
      expect(validatedServices, isNot(contains(LibraryPage.libraryUrl)));
      expect(WebVpnCompat.instance.isGatewayLoggedIn, isTrue);
      expect(ZhengfangAuth.instance.mode, ZhengfangMode.direct);
      // WebView 打开的是 WebVPN 代理后的站点根，绝不是 ssoFromDingDing
      // （它作为 WebView 入口会在 CAS oauth/forward 死循环）。
      expect(url, _proxiedSiteRoot);
      expect(url, isNot(_proxiedSsoEntry));
      // service URL 是 ticket 消费者而不是业务资源：业务会话由 ensure 的
      // ticket 回调建立，绝不对它再跑一次 getResource。
      expect(libraryServiceCalls, 0);
      // 但准备结果本身必须做一次真实落地校验（否则可能把 WebView 送进
      // SSO 回跳）；只请求站点根，不碰 service URL。
      expect(libraryResourceCalls, 1);
      // ensure + 落地校验后 Cookie 必须已同步，才把 URL 交给 WebView。
      expect(synced, isNotEmpty);
      expect(synced.last, url);
    });

    test('站点返回登录页时抛 CasAuthExpiredException', () async {
      DioClient.instance.unifiedAuthDio.httpClientAdapter =
          _WebVpnPortalAdapter();
      var libraryResourceCalls = 0;
      CasAuthBroker.debugGetResourceOverride =
          (
            url, {
            dio,
            needsLogin,
            cancelToken,
            Duration? timeout,
            deadline,
          }) async {
            if (url != CasService.webVpnGateway.serviceUrl) {
              libraryResourceCalls++;
              throw const CasAuthExpiredException();
            }
            return Response<List<int>>(
              data: utf8.encode('<html></html>'),
              requestOptions: RequestOptions(path: url),
              statusCode: 200,
            );
          };

      await expectLater(
        LibraryPage.prepareEntry(),
        throwsA(isA<CasAuthExpiredException>()),
      );
      // 统一认证明确失效：给原生登录引导，不交给 WebView 继续 SSO。
      expect(libraryResourceCalls, 1);
    });

    test('站点请求超时保留主会话', () async {
      DioClient.instance.unifiedAuthDio.httpClientAdapter =
          _WebVpnPortalAdapter();
      var libraryResourceCalls = 0;
      CasAuthBroker.debugGetResourceOverride =
          (
            url, {
            dio,
            needsLogin,
            cancelToken,
            Duration? timeout,
            deadline,
          }) async {
            if (url != CasService.webVpnGateway.serviceUrl) {
              libraryResourceCalls++;
              throw TimeoutException('reader');
            }
            return Response<List<int>>(
              data: utf8.encode('<html></html>'),
              requestOptions: RequestOptions(path: url),
              statusCode: 200,
            );
          };

      await expectLater(
        LibraryPage.prepareEntry(),
        throwsA(isA<TimeoutException>()),
      );
      // 网络未知不是登录过期：不得清全局会话。
      expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
      expect(libraryResourceCalls, 1);
    });
  });
}
