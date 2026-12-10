import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';
import '../network/route_failure.dart';
import '../network/campus_network_controller.dart';
import '../network/network_epoch.dart';
import '../network/route_gate.dart';
import '../network/webvpn_compat.dart';
import 'auth_failure.dart';
import 'auth_session_persistence.dart';
import 'cas_auth_broker.dart';
import 'credential_store.dart';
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
/// 1. [prepare]：确认统一认证主会话，按**目标 origin**
///    经 [RouteGate] 选直连 / WebVPN，WebVPN 时用
///    [CasService.webVpnGateway] 的真实逐跳 CAS 回调链补网关会话；
/// 2. 业务请求用 [CasRoute.url] 重建地址，自行用统一认证 Dio 发送；
/// 3. 命中登录 bounce 时调 [recover] 重验（调用方负责「至多重试一次」）。
///
/// 不变量：不写全局 `ZhengfangAuth.mode`、不 `markLoggedOut`、不清统一认证
/// CookieJar；明确失效抛 [CasAuthExpiredException]，具体协议/限流/传输异常
/// 保留原始类型与原因上抛，无具体异常的未知状态抛 [TimeoutException]。
class CasRoutedAccess {
  CasRoutedAccess._();

  /// 网关会话补建钩子，测试可注入以免真实联网。
  @visibleForTesting
  static Future<void> Function(CancelToken? token, DateTime? deadline)?
  debugGatewayEnsurer;

  /// 本地身份确认 + 选路 + （WebVPN 时）网关会话。
  ///
  /// 仅在本地确认统一认证会话有效（不提前请求业务直连回调，避免夜间或校外
  /// 直连不可达时提前失败，或提前消费一次性回调参数如畅行嘉大 tokenId）。
  /// [service] 仅供已注入自定义会话校验器的调用方使用；自行换票的调用方无需传入。
  static Future<CasRoute> prepare({
    CasService? service,
    required String targetUrl,
    ZhengfangMode? preferredMode,
    bool allowReverseFallback = true,
    bool rethrowGatewayAuthExpired = false,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async {
    final auth = UnifiedAuthService.instance;
    await auth.restoreSession(syncWebViewCookies: false);
    if (!auth.isLoggedIn) {
      throw const CasAuthExpiredException();
    }
    if (service != null && auth.hasCustomSessionValidator) {
      await _ensureCasSession(
        service,
        restoreFromStore: false,
        cancelToken: cancelToken,
        deadline: deadline,
      );
    }
    final identity = await _routeIdentity();
    final lease = await RouteGate.instance.acquire(
      Uri.parse(targetUrl),
      scope: 'cas-gateway',
      sessionRevision: identity,
      preferredMode: preferredMode,
      prepareWebVpn: (token, dl) => ensureGateway(
        token,
        dl,
        rethrowAuthExpired: rethrowGatewayAuthExpired,
      ),
      allowReverseFallback: allowReverseFallback,
      cancelToken: cancelToken,
      deadline: deadline,
    );
    await _requireCurrent(identity);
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
    if (route.isWebVpn) {
      final identity = await _routeIdentity();
      await ensureGateway(cancelToken, deadline);
      await _requireCurrent(identity);
    }
    // 畅行自行换取 tokenId。体测则在选定路由消费自身的 CAS 回调。
    final resourceHandlesExchange = service == CasService.changxing;
    if (!resourceHandlesExchange ||
        UnifiedAuthService.instance.hasCustomSessionValidator) {
      await _ensureCasSession(
        service,
        restoreFromStore: false,
        useWebVpn: route.isWebVpn,
        cancelToken: cancelToken,
        deadline: deadline,
      );
    } else if (!UnifiedAuthService.instance.isLoggedIn) {
      throw const CasAuthExpiredException();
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
    bool? useWebVpn,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async {
    final result = await CasSession.ensureDetailed(
      service.serviceUrl,
      restoreFromStore: restoreFromStore,
      syncWebViewCookies: false,
      useWebVpn: useWebVpn,
      cancelToken: cancelToken,
      deadline: deadline,
    );
    switch (result.status) {
      case CasSessionStatus.active:
        return;
      case CasSessionStatus.inactive:
        final error = result.error;
        if (error is CasAuthExpiredException) {
          Error.throwWithStackTrace(
            error,
            result.stackTrace ?? StackTrace.current,
          );
        }
        throw const CasAuthExpiredException();
      case CasSessionStatus.unknown:
        final error = result.error;
        if (error != null) {
          Error.throwWithStackTrace(
            error,
            result.stackTrace ?? StackTrace.current,
          );
        }
        throw TimeoutException('统一认证暂时无法连接，请稍后重试');
    }
  }

  static Future<(String?, int, int, NetworkEpoch)> _routeIdentity() async {
    final auth = UnifiedAuthService.instance;
    final epoch = await AuthSessionPersistence.instance.readEpoch(
      CredentialSessionDomain.unified,
    );
    return (
      auth.verifiedAccount,
      auth.sessionRevision,
      epoch,
      CasAuthBroker.networkGeneration,
    );
  }

  static Future<void> _requireCurrent(
    (String?, int, int, NetworkEpoch) identity,
  ) async {
    final current = await _routeIdentity();
    identity.$4.check();
    if (current != identity) {
      throw TimeoutException('认证会话已变化，请重试');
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
    DateTime? deadline, {
    bool rethrowAuthExpired = false,
  }) async {
    final hook = debugGatewayEnsurer;
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    try {
      if (hook != null) {
        await hook(cancelToken, deadline);
        return;
      }
      await CasAuthBroker.completeGatewayExchange(
        cancelToken: cancelToken,
        deadline: deadline,
      );
    } on CasAuthExpiredException {
      if (rethrowAuthExpired) rethrow;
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
    } on DioException catch (error, stack) {
      epoch.allowFailureTranslation(error, stack);
      if (AuthFailureClassifier.fromTransport(error) ==
              AuthFailureKind.localBackpressure ||
          (CancelToken.isCancel(error) &&
              (cancelToken?.isCancelled ?? false))) {
        rethrow;
      }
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
    CasAuthBroker.webVpnGatewayResponseNeedsLogin(response);
