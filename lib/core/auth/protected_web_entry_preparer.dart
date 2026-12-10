import 'dart:async';

import 'package:dio/dio.dart';

import '../network/campus_network_controller.dart';
import '../network/dio_client.dart';
import '../network/route_failure.dart';
import '../network/webvpn_compat.dart';
import 'cas_auth_broker.dart';
import 'cas_routed_access.dart';
import 'connect_mode_resolver.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// 受保护 Web 入口的统一准备流程（PRD 0.7.0 §27 / §32）。
///
/// 先确认 CAS 身份并准备选定路由。服务大厅返回的 SSO URL 仅表示可交接
/// 给 WebView。业务就绪需等待 SPA 兑换 token 后取得受保护的 API 响应。
///
/// 与校园卡账单页 `CampusCardService.prepareStatusPage` 同一套顺序；
/// 目标 URL 绝不能再当作 CAS service 传给 [CasSession.ensure]。
class ProtectedWebEntryPreparer {
  ProtectedWebEntryPreparer._();

  static Future<String> prepare({
    required String targetUrl,
    required String serviceUrl,
    bool forceWebVpn = false,
    bool ensureServiceSession = true,
    String gatewayTimeoutMessage = '网关暂时无法连接',
    String authTimeoutMessage = '统一认证暂时无法连接',
  }) => CampusNetworkController.instance.operationEpoch.run(() async {
    final network = CampusNetworkController.instance.operationEpoch;
    network.check();
    await DioClient.instance.ensureInitialized();
    network.check();
    final auth = UnifiedAuthService.instance;
    await auth.restoreSession(syncWebViewCookies: false);
    if (!auth.isLoggedIn) {
      throw const CasAuthExpiredException();
    }

    final authRevision = auth.sessionRevision;
    network.check();
    final deadline = DateTime.now().add(CasAuthBroker.defaultResourceBudget);
    final target = Uri.parse(targetUrl);

    void checkStillCurrent() {
      if (auth.sessionRevision != authRevision || !auth.isLoggedIn) {
        throw const CasAuthExpiredException();
      }
      network.check();
    }

    Future<CasRoute> prepareRoute({required bool requireWebVpn}) async {
      final CasRoute route;
      try {
        route = await CasRoutedAccess.prepare(
          targetUrl: targetUrl,
          preferredMode: requireWebVpn ? ZhengfangMode.webVpn : null,
          allowReverseFallback: !requireWebVpn,
          rethrowGatewayAuthExpired: true,
          deadline: deadline,
        );
      } on RouteFailure catch (error) {
        if (error.reason != RouteFailureReason.webVpnGatewayFailed) rethrow;
        throw TimeoutException(gatewayTimeoutMessage);
      }
      checkStillCurrent();
      if (route.isWebVpn) WebVpnCompat.instance.markGatewayLoggedIn();
      return route;
    }

    Future<String> ensureService(CasRoute route) async {
      if (route.isWebVpn && serviceUrl == CasService.webVpnGateway.serviceUrl) {
        return route.url(targetUrl); // RouteGate 已换取网关票据。
      }
      final result = await CasSession.ensureDetailed(
        serviceUrl,
        restoreFromStore: false,
        syncWebViewCookies: false,
        useWebVpn: route.isWebVpn,
        handoffToWebView:
            serviceUrl == CasService.ydd.serviceUrl &&
            target.host == 'mobilehall.zjxu.edu.cn',
        deadline: deadline,
      );
      if (result.isActive) return route.url(targetUrl);
      final error = result.error;
      if (error is MobileHallWebViewSsoRequiredException &&
          serviceUrl == CasService.ydd.serviceUrl &&
          target.host == 'mobilehall.zjxu.edu.cn') {
        return error.handoff.toString();
      }
      if (error != null) {
        Error.throwWithStackTrace(
          error,
          result.stackTrace ?? StackTrace.current,
        );
      }
      if (result.isInactive) throw const CasAuthExpiredException();
      throw TimeoutException(authTimeoutMessage);
    }

    var route = await prepareRoute(requireWebVpn: forceWebVpn);
    String url;
    if (!ensureServiceSession) {
      // 目标站点没有注册的 CAS service：网关会话已由选路准备完成，直接按本次
      // 路由给出地址（WebVPN 时即代理 URL）。
      url = route.url(targetUrl);
    } else {
      try {
        url = await ensureService(route);
      } catch (error) {
        final redirected = error is CasWebVpnRedirectException;
        final connectionFailure =
            error is DioException &&
            error.requestOptions.uri.origin == target.origin &&
            isRouteConnectionFailure(error);
        if (forceWebVpn ||
            route.isWebVpn ||
            (!redirected && !connectionFailure) ||
            const CasRoute(ZhengfangMode.webVpn).url(targetUrl) == targetUrl) {
          rethrow;
        }
        checkStillCurrent();
        if (redirected) {
          ConnectModeResolver.instance.markWebVpnRedirected(target);
        }
        CasRoutedAccess.invalidateRoute(targetUrl);
        route = await prepareRoute(requireWebVpn: true);
        url = await ensureService(route);
      }
    }
    checkStillCurrent();

    if (route.isWebVpn) {
      final webVpnRoot = '${WebVpnCompat.webVpnBase}/';
      if (url != webVpnRoot) {
        await auth.syncCookiesToWebViewForUrl(webVpnRoot, verify: true);
      }
    }
    checkStillCurrent();
    final cookieUrl = url.split(RegExp(r'[?#]')).first;
    await auth.syncCookiesToWebViewForUrl(cookieUrl, verify: true);
    checkStillCurrent();
    return url;
  });
}
