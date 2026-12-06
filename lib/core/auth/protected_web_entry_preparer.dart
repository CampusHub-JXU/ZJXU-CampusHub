import 'dart:async';

import '../network/campus_network_controller.dart';
import '../network/dio_client.dart';
import '../network/webvpn_compat.dart';
import 'cas_auth_broker.dart';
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
    await UnifiedAuthService.instance.restoreSession(syncWebViewCookies: false);
    if (!UnifiedAuthService.instance.isLoggedIn) {
      throw const CasAuthExpiredException();
    }

    final authRevision = UnifiedAuthService.instance.sessionRevision;
    final netGeneration = CampusNetworkController.instance.generation;

    void checkStillCurrent() {
      if (UnifiedAuthService.instance.sessionRevision != authRevision ||
          !UnifiedAuthService.instance.isLoggedIn) {
        throw const CasAuthExpiredException();
      }
      if (CampusNetworkController.instance.generation != netGeneration) {
        throw TimeoutException('网络已切换，请重试');
      }
    }

    final gateway = await WebVpnCompat.instance.ensureGatewaySessionResult(
      syncWebViewCookies: false,
      targetUrl: targetUrl,
      forceWebVpn: forceWebVpn,
    );
    if (gateway.ready == false) throw const CasAuthExpiredException();
    if (gateway.ready == null) throw TimeoutException(gatewayTimeoutMessage);
    checkStillCurrent();

    final sessionStatus = await CasSession.ensure(
      serviceUrl,
      syncWebViewCookies: false,
    );
    if (sessionStatus == CasSessionStatus.inactive) {
      throw const CasAuthExpiredException();
    }
    if (sessionStatus == CasSessionStatus.unknown) {
      throw TimeoutException(authTimeoutMessage);
    }
    checkStillCurrent();

    final url = gateway.selectedMode == ZhengfangMode.webVpn
        ? WebVpnCompat.instance.buildProxyUrl(targetUrl)
        : targetUrl;
    if (gateway.selectedMode == ZhengfangMode.webVpn) {
      final webVpnRoot = '${WebVpnCompat.webVpnBase}/';
      if (url != webVpnRoot) {
        await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(
          webVpnRoot,
          verify: true,
        );
      }
    }
    checkStillCurrent();
    await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(
      url,
      verify: true,
    );
    checkStillCurrent();
    return url;
  }
}
