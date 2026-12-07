import 'dart:async';

import '../network/campus_network_controller.dart';
import '../network/dio_client.dart';
import '../network/route_failure.dart';
import '../network/webvpn_compat.dart';
import 'cas_auth_broker.dart';
import 'cas_routed_access.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// 受保护 Web 入口的统一准备流程（PRD 0.7.0 §27 / §32）。
///
/// 校外访问校内业务页时，CAS 主会话、WebVPN（wengine）网关会话、业务侧
/// CAS service 三者缺一不可：只有三者都就绪，页面自身的 SSO 跳转才会直接
/// 带票回跳，否则会停在登录页（服务大厅曾因此报 `{"errorCode":3,"not supported"}`）。
///
/// 与校园卡账单页 `CampusCardService.prepareStatusPage` 同一套顺序；
/// 目标 URL 绝不能再当作 CAS service 传给 [CasSession.ensure]。
class ProtectedWebEntryPreparer {
  ProtectedWebEntryPreparer._();

  static Future<String> prepare({
    required String targetUrl,
    required String serviceUrl,
    bool forceWebVpn = false,
    String gatewayTimeoutMessage = '网关暂时无法连接',
    String authTimeoutMessage = '统一认证暂时无法连接',
  }) async {
    await DioClient.instance.ensureInitialized();
    final auth = UnifiedAuthService.instance;
    await auth.restoreSession(syncWebViewCookies: false);
    if (!auth.isLoggedIn) {
      throw const CasAuthExpiredException();
    }

    final authRevision = auth.sessionRevision;
    final netGeneration = CampusNetworkController.instance.generation;

    void checkStillCurrent() {
      if (auth.sessionRevision != authRevision || !auth.isLoggedIn) {
        throw const CasAuthExpiredException();
      }
      if (CampusNetworkController.instance.generation != netGeneration) {
        throw TimeoutException('网络已切换，请重试');
      }
    }

    Future<CasRoute> prepareRoute({required bool requireWebVpn}) async {
      final CasRoute route;
      try {
        route = await CasRoutedAccess.prepare(
          targetUrl: targetUrl,
          preferredMode: requireWebVpn ? ZhengfangMode.webVpn : null,
          allowReverseFallback: !requireWebVpn,
          rethrowGatewayAuthExpired: true,
        );
      } on RouteFailure catch (error) {
        if (error.reason != RouteFailureReason.webVpnGatewayFailed) rethrow;
        throw TimeoutException(gatewayTimeoutMessage);
      }
      checkStillCurrent();
      if (route.isWebVpn) WebVpnCompat.instance.markGatewayLoggedIn();
      return route;
    }

    Future<void> ensureService(CasRoute route) async {
      if (route.isWebVpn && serviceUrl == CasService.webVpnGateway.serviceUrl) {
        return; // RouteGate 已换取网关票据。
      }
      final result = await CasSession.ensureDetailed(
        serviceUrl,
        syncWebViewCookies: false,
      );
      if (result.isActive) return;
      final error = result.error;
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
    try {
      await ensureService(route);
    } on CasAuthExpiredException {
      rethrow;
    } on AuthRateLimitException {
      rethrow;
    } catch (_) {
      if (forceWebVpn || route.isWebVpn) rethrow;
      checkStillCurrent();
      CasRoutedAccess.invalidateRoute(targetUrl);
      route = await prepareRoute(requireWebVpn: true);
      await ensureService(route);
    }
    checkStillCurrent();

    final url = route.url(targetUrl);
    if (route.isWebVpn) {
      final webVpnRoot = '${WebVpnCompat.webVpnBase}/';
      if (url != webVpnRoot) {
        await auth.syncCookiesToWebViewForUrl(webVpnRoot, verify: true);
      }
    }
    checkStillCurrent();
    await auth.syncCookiesToWebViewForUrl(url, verify: true);
    checkStillCurrent();
    return url;
  }
}
