import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';
import '../network/route_failure.dart';
import '../network/route_gate.dart';
import '../network/webvpn_compat.dart';
import 'cas_auth_broker.dart';
import 'login_page_detection.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// 一次业务访问选定的路由：直连或 WebVPN，以及据此重建 URL 的方式。
///
/// 只描述「这一次」选路，不读、不写全局 [ZhengfangAuth.mode]。
@immutable
class CasRoute {
  const CasRoute(this.mode);

  final ZhengfangMode mode;

  bool get isWebVpn => mode == ZhengfangMode.webVpn;

  /// 把直连形态的资源 URL 重建为本次路由的实际请求地址。
  /// WebVPN 下按 [WebVpnCompat] 的 host 映射改写；无映射的 host 原样返回。
  String url(String directUrl) =>
      isWebVpn ? WebVpnCompat.instance.buildProxyUrl(directUrl) : directUrl;
}

/// 「统一认证 CAS 业务接入」的共享选路入口。
///
/// 业务服务不再各自拼「`CasSession.ensure` → 选路 → 补 WebVPN 网关」：
/// 1. [prepare]：用注册的 [CasService] 确认统一认证主会话，按**目标 origin**
///    经 [RouteGate] 选直连 / WebVPN，WebVPN 时用
///    [CasService.webVpnGateway] 的真实逐跳 CAS 回调链补网关会话；
/// 2. 业务请求用 [CasRoute.url] 重建地址，自行用统一认证 Dio 发送；
/// 3. 命中登录 bounce 时调 [recover] 重验（调用方负责「至多重试一次」）。
///
/// 不变量：不写全局 `ZhengfangAuth.mode`、不 `markLoggedOut`、不清统一认证
/// CookieJar；明确失效抛 [CasAuthExpiredException]，网络不确定抛
/// [TimeoutException]（调用方不得据此判定登录过期）。
class CasRoutedAccess {
  CasRoutedAccess._();

  /// 网关会话补建钩子，测试可注入以免真实联网。
  @visibleForTesting
  static Future<void> Function(CancelToken? token, DateTime? deadline)?
  debugGatewayEnsurer;

  /// 会话确认 + 选路 + （WebVPN 时）网关会话。
  static Future<CasRoute> prepare({
    required CasService service,
    required String targetUrl,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async {
    await _ensureCasSession(service);
    final auth = UnifiedAuthService.instance;
    final identity = (auth.verifiedAccount, auth.sessionRevision);
    final lease = await RouteGate.instance.acquire(
      Uri.parse(targetUrl),
      scope: 'cas-gateway',
      sessionRevision: identity,
      prepareWebVpn: ensureGateway,
      cancelToken: cancelToken,
      deadline: deadline,
    );
    if (identity != (auth.verifiedAccount, auth.sessionRevision)) {
      throw const CasAuthExpiredException();
    }
    return CasRoute(lease.mode);
  }

  /// 业务 bounce 后的一次恢复：重建网关会话（WebVPN）并重验 CAS service。
  /// 绝不 `markLoggedOut`、不清全局会话。
  static Future<void> recover(
    CasRoute route, {
    required CasService service,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async {
    // 先确认主会话，再补网关：网关落回登录页才能安全地归因为网关失败，
    // 而不是把主会话过期误报成网关异常。
    await _ensureCasSession(service, restoreFromStore: false);
    if (route.isWebVpn) {
      await ensureGateway(cancelToken, deadline);
    }
  }

  /// 「attempt → 命中 [CasAuthExpiredException] → [recover] → 仅再试一次」。
  ///
  /// 第二次仍抛 [CasAuthExpiredException] 时原样上抛，由调用方映射为业务
  /// 异常（不清全局会话）。[beforeRecover] / [afterRecover] 供调用方在恢复前后
  /// 复核身份（抛出的异常原样上抛）；本方法不做任何 guard 判断。
  static Future<T> withRecoverOnce<T>({
    required CasRoute route,
    required CasService service,
    required Future<T> Function() attempt,
    CancelToken? cancelToken,
    DateTime? deadline,
    void Function()? beforeRecover,
    void Function()? afterRecover,
  }) async {
    try {
      return await attempt();
    } on CasAuthExpiredException {
      beforeRecover?.call();
      await recover(
        route,
        service: service,
        cancelToken: cancelToken,
        deadline: deadline,
      );
      afterRecover?.call();
      return attempt();
    }
  }

  static Future<void> _ensureCasSession(
    CasService service, {
    bool restoreFromStore = true,
  }) async {
    final status = await CasSession.ensure(
      service.serviceUrl,
      restoreFromStore: restoreFromStore,
      syncWebViewCookies: false,
    );
    switch (status) {
      case CasSessionStatus.active:
        return;
      case CasSessionStatus.inactive:
        throw const CasAuthExpiredException();
      case CasSessionStatus.unknown:
        throw TimeoutException('统一认证暂时无法连接，请稍后重试');
    }
  }

  /// 业务已证实本次路由 / 网关会话失效（登录 bounce、传输层失败）时丢弃
  /// [targetUrl] 对应 origin 的租约缓存；下次 [prepare] 重新选路并重建网关
  /// 会话。供持有自有选路缓存的业务层在丢弃本地缓存时同步传播。
  static void invalidateRoute(String targetUrl) {
    RouteGate.instance.invalidateTarget(Uri.parse(targetUrl));
  }

  static Future<void> ensureGateway(
    CancelToken? cancelToken,
    DateTime? deadline,
  ) async {
    final hook = debugGatewayEnsurer;
    try {
      if (hook != null) {
        await hook(cancelToken, deadline);
        return;
      }
      await CasAuthBroker.getResource(
        CasService.webVpnGateway.serviceUrl,
        cancelToken: cancelToken,
        deadline: deadline,
        needsLogin: webVpnGatewayResponseNeedsLogin,
        // WebVPN 登录页可能带着上一跳未登录资源的重定向记忆（如
        // `/http/.../weixin/login.jsp?ticket=...`）；CAS 换票完成并下发网关
        // Cookie 后若继续跟随该跳转，会重放已失效的 ticket 导致业务端 500。
        // 只要网关已放行到 `/http/` 或 `/https/` 代理路径，网关会话即已就绪。
        stopAtRedirect: (next) =>
            next.host == 'webvpn.zjxu.edu.cn' &&
            (next.path.startsWith('/http/') || next.path.startsWith('/https/')),
      );
    } on CasAuthExpiredException {
      // 进入网关前已校验过统一认证主会话；网关仍落回登录页说明网关票据
      // 兑换失败，不能当作全局统一认证过期，否则上层会反复重新认证。
      throw RouteFailure(RouteFailureReason.webVpnGatewayFailed);
    } on StateError catch (error) {
      // 逐跳链路异常（重定向超限 / 缺 Location）：网关状态不确定，非登录过期。
      AppLogger.instance.auth(
        LogLevel.warn,
        'WebVPN 网关会话建立失败（链路异常）: ${error.runtimeType}',
      );
      throw RouteFailure(RouteFailureReason.webVpnGatewayFailed);
    } on TimeoutException {
      throw RouteFailure(RouteFailureReason.webVpnGatewayFailed);
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      AppLogger.instance.auth(
        LogLevel.warn,
        'WebVPN 网关会话建立失败（网络异常）: ${describeGatewayDioFailure(error)}',
      );
      throw RouteFailure(RouteFailureReason.webVpnGatewayFailed);
    }
  }
}

/// 网关换票失败的诊断描述：异常类型 + 状态码 + 出错那一跳的 host/path。
/// 去掉 query、fragment 与 `;jsessionid` 等路径参数，ticket 与会话标识
/// 不进日志。
String describeGatewayDioFailure(DioException error) {
  final status = error.response?.statusCode;
  final uri = error.response?.realUri ?? error.requestOptions.uri;
  final path = uri.path.split(';').first;
  return '${error.type} status=${status ?? '-'} at ${uri.host}$path';
}

/// [CasAuthBroker.getResource] 的 `needsLogin` 适配：对响应应用
/// [isWebVpnGatewayLoginBounce]。
bool webVpnGatewayResponseNeedsLogin(Response<List<int>> response) =>
    isWebVpnGatewayLoginBounce(
      response.realUri.toString(),
      utf8.decode(response.data ?? const [], allowMalformed: true),
    );
