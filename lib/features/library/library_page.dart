import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/login_page_detection.dart';
import '../../core/auth/protected_web_entry_preparer.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/network/webvpn_compat.dart';
import '../../shared/widgets/unified_auth_protected_webview_page.dart';
import '../../shared/widgets/webview_page.dart';
import 'library_login_help.dart';
import 'library_service.dart';
import 'library_session.dart';

/// 官网按校方当前路由打开，不预先请求移动读者服务的 CAS 回调。
class LibraryPortalPage extends StatefulWidget {
  const LibraryPortalPage({super.key});

  static const portalUrl = 'https://lib.zjxu.edu.cn/';

  @visibleForTesting
  static Future<String> Function()? debugPreparePortalOverride;

  @override
  State<LibraryPortalPage> createState() => _LibraryPortalPageState();
}

class _LibraryPortalPageState extends State<LibraryPortalPage> {
  static const _portalUrl = LibraryPortalPage.portalUrl;
  bool _needsWebVpnPortal = false;

  bool _handleAuthBounce(String url) {
    if (!isWebViewAuthBounceUrl(url) && !isWebVpnPortalUrl(url)) return false;
    if (mounted && !_needsWebVpnPortal) {
      setState(() => _needsWebVpnPortal = true);
    }
    return true;
  }

  Future<String> _prepareWebVpnPortalEntry() {
    final override = LibraryPortalPage.debugPreparePortalOverride;
    if (override != null) return override();
    return ProtectedWebEntryPreparer.prepare(
      targetUrl: _portalUrl,
      serviceUrl: CasService.webVpnGateway.serviceUrl,
      forceWebVpn: true,
      gatewayTimeoutMessage: '图书馆网关暂时无法连接',
      authTimeoutMessage: '图书馆认证暂时无法连接',
    );
  }

  List<Widget> _buildActions(BuildContext context) => [
    IconButton(
      tooltip: '读者服务（WebVPN）',
      icon: const Icon(Icons.badge_outlined),
      onPressed: () => context.pushNamed('library-reader'),
    ),
    IconButton(
      tooltip: '我的借阅',
      icon: const Icon(Icons.menu_book_outlined),
      onPressed: () => context.pushNamed('library-borrows'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    if (_needsWebVpnPortal) {
      return UnifiedAuthProtectedWebViewPage(
        title: LibraryPage.titleText,
        url: _portalUrl,
        serviceUrl: CasService.webVpnGateway.serviceUrl,
        preparationFailureMessage: '暂时无法通过 WebVPN 打开图书馆官网，请稍后重试。',
        prepareAuthenticatedUrl: _prepareWebVpnPortalEntry,
        loginDescription: LibraryPage.authLoginDescription,
        preserveSessionOnAuthBounce: true,
        emulateDingTalkEnvironment: false,
        showWebViewBottomBackButton: true,
        onHomePressed: () => context.goNamed('home'),
        appBarActions: _buildActions(context),
      );
    }
    return WebViewPage(
      title: '图书馆',
      url: _portalUrl,
      emulateDingTalkEnvironment: false,
      showWebViewBottomBackButton: true,
      onHomePressed: () => context.goNamed('home'),
      onNavigationRequest: (_, uri) async => _handleAuthBounce(uri.toString())
          ? NavigationActionPolicy.CANCEL
          : null,
      onLoadStop: (_, url) async {
        _handleAuthBounce(url);
      },
      appBarActions: _buildActions(context),
    );
  }
}

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  static const titleText = '图书馆';

  /// 图书馆站点根：受保护 WebView 的实际入口。
  ///
  /// 它不是 CAS service，也不是 SSO 入口：站点根只渲染站点自带的
  /// 「一卡通/密码」登录页（`#!/User/Index/login`）。图书馆注册的 CAS
  /// 回调 `Info/Thirdparty/ssoFromDingDing` 不适用于此入口。
  static const libraryUrl = 'https://libapp.zjxu.edu.cn/';

  /// 统一认证成功后，图书馆网页可能仍要求它自己的一卡通 / 卡证密码。
  ///
  /// 这段文案在「已登录」与「未登录（原生 [AuthRequiredView] 兜底）」两种状态
  /// 都会出现，所以只说统一认证是打开网关的前提、不是图书馆网站的账号登录，
  /// 不写「已通过统一认证」这类只在一种状态成立的话。详细说明见
  /// [LibraryLoginHelp]。
  static const authLoginDescription = '统一认证用于经 WebVPN 打开图书馆，进入后图书馆网站可能还需单独登录。';

  /// 测试替身：跳过真实网关/CAS 网络准备。
  @visibleForTesting
  static Future<String> Function()? debugPrepareEntryOverride;

  /// 测试替身：只替换「准备入口」这一步，后面的落地校验仍然执行。
  @visibleForTesting
  static Future<String> Function()? debugPreparerOverride;

  /// 测试替身：替换落地校验的网络请求。
  @visibleForTesting
  static Future<Response<List<int>>> Function(String url)? debugLandingFetcher;

  /// 站内入口准备（PRD 0.7.0 §32）。
  ///
  /// 读者站点有独立登录页，只需建立网关会话后访问站点根。钉钉回调
  /// 返回 502 不代表网关或站点根不可用，不能用来校验读者服务。
  ///
  /// 准备成功后还会用 [verifyPreparedLanding] 取一次实际响应：只有最终地址
  /// 落在图书馆站点（或其 WebVPN 代理前缀）且不是 CAS / 网关登录页、SSO
  /// 中间页（`oauth/forward`、`ssoFromDingDing`）时才算成功。否则入口本身
  /// 就会把 WebView 带进 SSO 回跳，先在原生层失败，避免「登录循环」。
  static Future<String> prepareEntry() async {
    final override = debugPrepareEntryOverride;
    if (override != null) return override();

    final preparer = debugPreparerOverride;
    final prepared = preparer != null
        ? await preparer()
        : await ProtectedWebEntryPreparer.prepare(
            targetUrl: libraryUrl,
            serviceUrl: CasService.webVpnGateway.serviceUrl,
            // 设备日志：libapp 直连探测 302「可达」，但 WebView 直连必被断开
            // （net::ERR_CONNECTION_CLOSED），所以图书馆固定走 WebVPN 代理。
            forceWebVpn: true,
            gatewayTimeoutMessage: '图书馆网关暂时无法连接',
            authTimeoutMessage: '图书馆认证暂时无法连接',
          );
    final landing = await verifyPreparedLanding(prepared);
    // 校验请求可能刷新 / 落下网关 Cookie，进入 WebView 前再同步一次。
    final auth = UnifiedAuthService.instance;
    if (isWebVpnHostUrl(landing)) {
      await auth.syncCookiesToWebViewForUrl(
        '${WebVpnCompat.webVpnBase}/',
        verify: true,
      );
    }
    await auth.syncCookiesToWebViewForUrl(landing, verify: true);
    return landing;
  }

  /// 校验准备后的入口是否真的落在图书馆业务页，而不是登录页 / SSO 中间页。
  ///
  /// 这是「图书馆登录循环」的根因防线：此前只确认网关就绪 + CAS service
  /// 有效，就把代理站点根交给 WebView；若网关票据实际未生效，站点会经
  /// `ssoFromDingDing` → CAS `oauth/forward` 无限回跳。现在先在原生层取一次
  /// 真实响应，失败就按认证 / 网络问题返回，不让 WebView 进入回跳链路。
  @visibleForTesting
  static Future<String> verifyPreparedLanding(String url) async {
    final fetcher = debugLandingFetcher ?? _fetchLanding;
    final response = await fetcher(url);
    if ((response.statusCode ?? 0) >= 400 || response.statusCode == 204) {
      throw StateError('图书馆读者服务未返回页面');
    }
    final location = response.headers.value('location');
    final requested = Uri.parse(url);
    final finalUrl = (location != null && location.trim().isNotEmpty)
        ? requested.resolve(location.trim()).toString()
        : response.realUri.toString();
    ensureLibraryLanding(
      requestedUrl: url,
      realUrl: finalUrl,
      html: _responseHtml(response),
    );
    if (response.statusCode != 200 || _responseHtml(response).trim().isEmpty) {
      throw StateError('图书馆读者服务未返回页面');
    }
    if (isWebVpnHostUrl(url) && !isWebVpnHostUrl(finalUrl)) {
      throw StateError('图书馆读者服务已离开 WebVPN');
    }
    return finalUrl;
  }

  static Future<Response<List<int>>> _fetchLanding(String url) {
    return CasAuthBroker.getResource(
      url,
      timeout: const Duration(seconds: 10),
      // 命中登录页 / SSO 中间页就停下，不再继续消费 ticket 或重放回跳。
      stopAtRedirect: (next) =>
          classifyLoginUrl(next.toString()) != null ||
          isWebVpnPortalUrl(next.toString()) ||
          isSsoIntermediateLandingUrl(next.toString()),
    );
  }

  static String _responseHtml(Response<List<int>> response) {
    final data = response.data;
    return switch (data) {
      List<int>() => utf8.decode(data, allowMalformed: true),
      _ => '',
    };
  }

  /// 最终地址是否仍是图书馆站点：直连 `libapp.zjxu.edu.cn`，或本 App 为该
  /// 站点登记的 WebVPN 代理前缀。
  static bool isLibraryLandingUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    if (uri.host.toLowerCase() == Uri.parse(libraryUrl).host) return true;
    if (uri.host.toLowerCase() != 'webvpn.zjxu.edu.cn') return false;
    final proxyPath = Uri.parse(WebVpnCompat.instance.buildProxyUrl(libraryUrl))
        .path;
    return uri.path.startsWith(proxyPath);
  }

  /// 入口落地的成功判据：真实最终地址在图书馆站点内，且响应不是
  /// CAS / WebVPN 登录页、站点 SSO 入口或 `oauth/forward` 回跳页。
  ///
  /// 明确登录页 → [CasAuthExpiredException]（走原生登录引导）；
  /// SSO 中间页 / 空响应 / 非图书馆地址 → [TimeoutException]（可重试，
  /// 但不再把用户送进回跳循环）。
  @visibleForTesting
  static void ensureLibraryLanding({
    required String requestedUrl,
    required String realUrl,
    required String html,
  }) {
    final target = realUrl.trim().isEmpty ? requestedUrl : realUrl.trim();
    final lower = html.toLowerCase();
    final targetLower = target.toLowerCase();
    final loginPage =
        classifyLoginUrl(target) != null ||
        (html.trim().isNotEmpty && classifyLoginHtml(html) != null);
    if (loginPage) {
      throw const CasAuthExpiredException();
    }
    final ssoLoop =
        isSsoIntermediateLandingUrl(target) ||
        targetLower.contains('/wengine-vpn/') ||
        targetLower.contains('wengine-vpn-token-login') ||
        lower.contains('/oauth/forward/') ||
        lower.contains('ssofromdingding') ||
        lower.contains('"errorcode":3') ||
        lower.contains('wengine-vpn/denied') ||
        lower.contains('wengine-vpn-token-login') ||
        lower.contains('<title>webvpn');
    if (ssoLoop || isWebVpnPortalUrl(target)) {
      throw TimeoutException('图书馆入口仍在认证跳转，请稍后重试');
    }
    if (!isLibraryLandingUrl(target)) {
      throw TimeoutException('图书馆入口未返回图书馆页面，请稍后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    return UnifiedAuthProtectedWebViewPage(
      title: titleText,
      url: libraryUrl,
      serviceUrl: CasService.webVpnGateway.serviceUrl,
      preparationFailureMessage: '暂时无法通过 WebVPN 打开图书馆读者服务，请稍后重试。返回可浏览图书馆官网。',
      prepareAuthenticatedUrl: prepareEntry,
      loginDescription: authLoginDescription,
      // prepareEntry 已用注册 service 的 CasSession.ensure 确认统一认证主会话
      // 有效；此后 WebView 再被 CAS 弹回属于业务 / 网关 Cookie 问题，不是主
      // 会话过期。停在原生认证视图等用户显式重试，不清全局统一认证会话。
      preserveSessionOnAuthBounce: true,
      // 图书馆 SSO 经 CAS `oauth/forward`。App 注入的 dd mock 会让该页误判
      // 钉钉容器并自动改走钉钉 OAuth，随后固定 onFail 卡死（设备实测
      // 2026-09-12；体测页同为该问题，关闭模拟后恢复）。图书馆站点本身
      // 不依赖钉钉，关闭模拟让 CAS 流程正常走完。
      emulateDingTalkEnvironment: false,
      // 不开快速填充：图书馆登录页由自研 lrnw 框架控制，只有真实键盘输入
      // 才会写入它的表单模型；JS 写 value 会让「登录」按钮永久 disabled
      // （设备实测 2026-09-12），反而误导用户。详见 E3/E4 进展记录。
      showWebViewBottomBackButton: true,
      onHomePressed: () => context.goNamed('home'),
      // 「我的借阅」已是原生页（PRD 0.7.0 §34）：借阅/续借走汇图接口，
      // 令牌从这个 WebView 自己的 localStorage 取（隐藏 WebView 取不到，
      // 见 LibrarySession 说明）。
      onLoadStop: (controller, url) =>
          LibrarySession.instance.captureFrom(controller),
      appBarActions: <Widget>[
        // 非阻塞、可随时打开的说明：统一认证成功后，图书馆网页仍可能要求它
        // 自己的卡证密码；用户看到登录页时能就地查清边界，不必猜。
        IconButton(
          tooltip: LibraryLoginHelp.title,
          icon: const Icon(Icons.help_outline),
          onPressed: () => LibraryLoginHelp.show(context),
        ),
        IconButton(
          tooltip: '我的借阅',
          icon: const Icon(Icons.menu_book_outlined),
          onPressed: () => context.pushNamed('library-borrows'),
        ),
      ],
      // 书目详情改由原生页接管（PRD 0.7.0 §34）：汇图接口免登录即可给出
      // 索书号、馆藏位置与可借册数，比 H5 页面更直接。
      onNavigationRequest: (controller, uri) async {
        final bid = LibraryService.bidFromDetailUrl(uri);
        if (bid == null) return null;
        await context.pushNamed(
          'library-book',
          pathParameters: <String, String>{'bid': bid},
        );
        return NavigationActionPolicy.CANCEL;
      },
    );
  }
}
