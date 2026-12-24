import 'package:prism_ui/campus.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/cas_routed_access.dart';
import '../../core/auth/protected_web_entry_preparer.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/network/webvpn_routes.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/unified_auth_protected_webview_page.dart';
import '../../shared/widgets/webview_page.dart';

/// 服务大厅「校园卡消费记录」的独立受保护 WebView。
///
/// 服务大厅 SPA 会把主框架导航到 `http://ecard.zjxu.edu.cn:8013`（校内端口，
/// 校外不可达）。原页面直接放行该导航，WebView 走系统默认网络、既不经
/// `campus_network` 直连通道也不会改写成 WebVPN 代理，校外必然连接失败。
/// 这里改为拦截该导航，在独立页面里先选路（校内直连 / 校外 WebVPN 网关代理，
/// 端口段 `http-8013`）并同步 Cookie 后再加载。
class ServiceHallCardRecordsPage extends StatefulWidget {
  const ServiceHallCardRecordsPage({super.key, required this.url});

  static const titleText = '校园卡消费记录';
  static const origin = 'http://ecard.zjxu.edu.cn:8013';
  static const defaultUrl = '$origin/login.aspx?page=bill';

  final String url;

  /// 是否为需要改道打开的校园卡消费记录地址（主框架导航判定）。
  static bool isCardRecordsUri(Uri uri) =>
      uri.scheme == 'http' &&
      uri.host == 'ecard.zjxu.edu.cn' &&
      uri.port == 8013 &&
      uri.userInfo.isEmpty;

  /// 测试替身：跳过真实网关/CAS 网络准备。
  @visibleForTesting
  static Future<String> Function(String url, {required bool forceWebVpn})?
  debugPrepareEntryOverride;

  /// 入口准备：一卡通站点没有注册的 CAS service，只建网关会话与选路。
  static Future<String> prepareEntry(
    String targetUrl, {
    required bool forceWebVpn,
  }) async {
    final override = debugPrepareEntryOverride;
    if (override != null) return override(targetUrl, forceWebVpn: forceWebVpn);

    final url = await ProtectedWebEntryPreparer.prepare(
      targetUrl: targetUrl,
      serviceUrl: CasService.webVpnGateway.serviceUrl,
      forceWebVpn: forceWebVpn,
      ensureServiceSession: false,
      gatewayTimeoutMessage: '校园卡消费记录网关暂时无法连接',
    );
    // 消费记录站点自身会跳 CAS 回调，而 WebView 侧没有 newca 的 SSO Cookie
    // （网关代理形态下更会落在代理 CAS 登录页）。先在 Dart 侧把这条链路走完：
    // 停在票据回调处，再按本次路由请求回调，把业务 Cookie 落到共享 jar。
    Uri? ticketCallback;
    await CasAuthBroker.getResource(
      url,
      stopAtRedirect: (next) {
        if (next.queryParametersAll['ticket']?.isNotEmpty ?? false) {
          ticketCallback = next;
          return true;
        }
        return false;
      },
    );
    final callback = ticketCallback;
    if (callback != null) {
      await CasAuthBroker.getResource(
        WebVpnRoutes.isProxyUrl(url)
            ? WebVpnRoutes.buildProxyUrl(callback.toString())
            : callback.toString(),
      );
    }
    await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(
      url.split(RegExp(r'[?#]')).first,
      verify: true,
    );
    return url;
  }

  @override
  State<ServiceHallCardRecordsPage> createState() =>
      _ServiceHallCardRecordsPageState();
}

class _ServiceHallCardRecordsPageState
    extends State<ServiceHallCardRecordsPage> {
  bool _forceWebVpn = false;
  bool _unavailable = false;

  Future<bool> _handleLoadFailure(WebViewMainFrameLoadFailure failure) async {
    if (!mounted) return false;
    final connectionFailure =
        failure.type == WebResourceErrorType.CANNOT_CONNECT_TO_HOST ||
        failure.type == WebResourceErrorType.TIMEOUT;
    // 直连路由被选中但 WebView 实际连不上：丢弃该 origin 的租约，改走网关代理重试一次。
    if (!_forceWebVpn && connectionFailure) {
      CasRoutedAccess.invalidateRoute(widget.url);
      setState(() => _forceWebVpn = true);
      return true;
    }
    setState(() => _unavailable = true);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (_unavailable) {
      return Scaffold(
        appBar: GlassTopBar(
          title: const Text(ServiceHallCardRecordsPage.titleText),
        ),
        body: AppErrorView(
          title: '校园卡消费记录暂时无法连接',
          message: '校园卡账单可查看最近 5 笔消费。',
          retryLabel: '打开校园卡账单',
          onRetry: () => context.pushNamed('campus-card-bill'),
          secondaryAction: CampusButton(
            onPressed: () => context.pop(),
            variant: CampusButtonVariant.ghost,
            child: const Text('返回服务大厅'),
          ),
        ),
      );
    }
    return UnifiedAuthProtectedWebViewPage(
      key: ValueKey<bool>(_forceWebVpn),
      title: ServiceHallCardRecordsPage.titleText,
      url: widget.url,
      prepareAuthenticatedUrl: () => ServiceHallCardRecordsPage.prepareEntry(
        widget.url,
        forceWebVpn: _forceWebVpn,
      ),
      loginDescription: '校园卡消费记录需经统一认证访问',
      preparationFailureMessage: '校园卡消费记录暂时无法连接',
      preparationFailureAction: CampusButton(
        onPressed: () => context.pushNamed('campus-card-bill'),
        variant: CampusButtonVariant.ghost,
        child: const Text('打开校园卡账单'),
      ),
      onMainFrameLoadFailure: _handleLoadFailure,
      showHomeButton: true,
      onHomePressed: () => context.goNamed('home'),
    );
  }
}
