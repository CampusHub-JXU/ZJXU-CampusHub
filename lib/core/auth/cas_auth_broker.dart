import 'dart:async';
import 'dart:convert';
import 'dart:io' show Cookie;

import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart';

import '../academic/academic_exceptions.dart';
import '../logging/request_trace.dart';
import '../network/campus_network_controller.dart';
import '../network/campus_query_operation.dart';
import '../network/network_epoch.dart';
import '../network/cancel_token_x.dart';
import '../network/dio_client.dart';
import '../network/proxy_fallback.dart';
import '../network/route_failure.dart';
import '../network/shared_persist_cookie_jar.dart';
import 'isolated_auth_session.dart';
import '../network/webvpn_compat.dart';
import '../network/webvpn_routes.dart';
import 'academic_cas_sso_adapter.dart';
import 'auth_failure.dart';
import 'auth_rate_limiter.dart';
import 'auth_recovery_state_store.dart';
import 'auth_session_persistence.dart';
import 'credential_store.dart';
import 'login_page_detection.dart' as login_detection;
import 'unified_auth.dart';

/// 统一认证（newca CAS）业务接入注册表。
///
/// 全 App 所有通过统一身份认证 CAS 的业务 service 收敛于此，业务层禁止
/// 再散落 service URL 常量或手写 CAS 登录页判定（此前默认 URL 曾在
/// service_hall_page 重复硬编码、失效判定在 notice/epay 等处各写一份）。
///
/// service 是服务端注册的 ticket 回调，不一定是业务资源 URL。
/// 通知等资源应使用 [CasAuthBroker.getResource]，跟随站点提供的真实回调。
enum CasService {
  /// 一卡通移动端默认服务：服务大厅 ydd 通道（电费、「我的」等复用）。
  ydd(UnifiedAuthService.defaultServiceUrl),

  /// 校园卡余额页（FineReport h5 表单）。
  /// CAS service 参数不能带 fragment（#/form），否则 ticket 校验时
  /// service 不匹配导致认证失败。
  campusCardStatus(
    'https://mobilehall.zjxu.edu.cn/webroot/decision/view/form'
    '?op=h5&viewlet=xxkj%252Fmobile%252Fykt.frm',
  ),

  /// 图书馆移动端 SSO 入口（目标 URL 本身即 service）。
  librarySso('https://libapp.zjxu.edu.cn/Info/Thirdparty/ssoFromDingDing'),

  /// 体测服务（学生服务平台）CAS 回调：ticket 校验后建立该站业务会话。
  /// 资源页（`/weixin/main.jsp`、`/spQuery`）不是 service，禁止传给
  /// [CasSession.ensure]。
  physicalTest('http://jkjy.zjxu.edu.cn/weixin/login.jsp'),

  /// 易班/服务大厅「健康嘉大」的体测入口 CAS 回调。
  ///
  /// 与 [physicalTest] 指向同一学生服务平台，但登录回调是根路径
  /// `/login.jsp`；作为独立通道用于主通道失败回退与测速选路。
  physicalTestYiban('http://jkjy.zjxu.edu.cn/login.jsp'),

  /// 畅行嘉大（zhx）CAS 回调：ticket 校验后站点签发一次性 tokenId。
  /// 资源入口（`/api/cas_wap_login`、`/api/*`）不是 service，禁止传给
  /// [CasSession.ensure]；WebVPN 路由经 `zhx.zjxu.edu.cn` host 映射
  /// （端口段 `-8443`）改写。
  changxing('http://zhx.zjxu.edu.cn:8443/api/wap/cas_login_back'),

  /// 教务系统（正方）官方 CAS 桥接入口（casClient/jw）。
  academic(
    'https://newca.zjxu.edu.cn/casClient/login/jw?xtgl/index_initMenu.html=',
  ),

  /// WebVPN 网关会话（确需 WebVPN 的校内业务使用）。
  webVpnGateway(WebVpnCompat.webVpnGatewayServiceUrl),

  /// 第二课堂微信门户的 CAS ticket 回调。
  ///
  /// 必须是根路径 `/dekt/`（带尾斜杠）。实测 `service` 指向
  /// `/dekt/wx/index` 时 CAS 虽签发 ticket，但第二课堂不会消费，会话仍为游客；
  /// 只有 `/dekt/` 能完成 ticket 兑换并下发 `SESSION`。
  secondClassroom('https://twdekt.zjxu.edu.cn/dekt/');

  const CasService(this.serviceUrl);

  final String serviceUrl;
}

/// 统一认证会话三态。
enum CasSessionStatus {
  /// CAS 兑换完成，且有业务 Cookie 或网关放行证据。业务仍须验证其访问权限。
  active,

  /// 会话明确失效（CAS 入口拒绝会话，或本地无可信身份）。
  inactive,

  /// 校验请求本身失败（网络异常），无法下结论；调用方自行决定降级策略。
  unknown,
}

/// 统一认证会话确保的结构化结果：保留状态的同时保留原始异常、堆栈与失败阶段。
@immutable
class CasSessionResult {
  const CasSessionResult({
    required this.status,
    this.error,
    this.stackTrace,
    this.stage,
  });

  const CasSessionResult.active({this.stage})
    : status = CasSessionStatus.active,
      error = null,
      stackTrace = null;

  const CasSessionResult.inactive({this.error, this.stackTrace, this.stage})
    : status = CasSessionStatus.inactive;

  const CasSessionResult.unknown({this.error, this.stackTrace, this.stage})
    : status = CasSessionStatus.unknown;

  final CasSessionStatus status;
  final Object? error;
  final StackTrace? stackTrace;
  final String? stage;

  bool get isActive => status == CasSessionStatus.active;
  bool get isInactive => status == CasSessionStatus.inactive;
  bool get isUnknown => status == CasSessionStatus.unknown;
}

/// 统一认证会话确保入口。
///
/// 收敛各业务重复的
/// `restoreSession → isLoggedIn → validateSession → 判空降级` 样板
/// （此前在 campus_card / notice / epay / 受保护 WebView 各写一遍）。
class CasSession {
  CasSession._();

  /// 在 Dart 内消费回调，等交换完成后交付会话状态。
  /// WebView 调用方在 [syncWebViewCookies] 为 false 时可自行同步目标 Cookie。
  static Future<CasSessionStatus> ensure(
    String serviceUrl, {
    bool restoreFromStore = true,
    bool syncWebViewCookies = true,
    bool? useWebVpn,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async => (await ensureDetailed(
    serviceUrl,
    restoreFromStore: restoreFromStore,
    syncWebViewCookies: syncWebViewCookies,
    useWebVpn: useWebVpn,
    cancelToken: cancelToken,
    deadline: deadline,
  )).status;

  /// 与 [ensure] 相同的单飞交换与语义，但以 [CasSessionResult] 保留失败阶段与原始异常原因。
  static Future<CasSessionResult> ensureDetailed(
    String serviceUrl, {
    bool restoreFromStore = true,
    bool syncWebViewCookies = true,
    bool? useWebVpn,
    bool handoffToWebView = false,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async {
    final auth = UnifiedAuthService.instance;
    final network = CampusNetworkController.instance.operationEpoch;
    network.check();
    try {
      if (restoreFromStore) {
        await auth.restoreSession(syncWebViewCookies: false);
      }
      network.check();
      cancelToken.throwIfCancelled();
      if (!auth.isLoggedIn) {
        return const CasSessionResult.inactive(stage: 'session_check');
      }
      // 教务交换需要隔离 jar、验证学号和条件提交，由 AcademicCasSsoAdapter 持有。
      if (serviceUrl == CasService.academic.serviceUrl) {
        return const CasSessionResult.unknown(stage: 'academic_guard_required');
      }

      final result = await CasAuthBroker._completeExchangeDetailed(
        serviceUrl,
        useWebVpn: useWebVpn,
        handoffToWebView: handoffToWebView,
        cancelToken: cancelToken,
        deadline: deadline,
      );
      if (result.isActive && syncWebViewCookies) {
        unawaited(auth.syncCookiesToWebView().catchError((Object _) {}));
      }
      return result;
    } on DioException catch (error, stackTrace) {
      network.allowFailureTranslation(error, stackTrace);
      if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
      return CasSessionResult.unknown(
        error: error,
        stackTrace: stackTrace,
        stage: 'ensure_dio',
      );
    } on CasAuthExpiredException catch (error, stackTrace) {
      return CasSessionResult.inactive(
        error: error,
        stackTrace: stackTrace,
        stage: 'ensure_expired',
      );
    } catch (error, stackTrace) {
      network.allowFailureTranslation(error, stackTrace);
      return CasSessionResult.unknown(
        error: error,
        stackTrace: stackTrace,
        stage: 'ensure_unexpected',
      );
    }
  }
}

typedef _CasIdentity = (String?, int, NetworkEpoch);
typedef _ExchangeKey = (String, bool?, _CasIdentity, int);

class _ExchangeFlight {
  final token = CancelToken();
  late final Future<CasSessionResult> future;
  int waiters = 0;
  bool handoffClaimed = false;
}

/// 统一认证 CAS 接入的共享判定与异常。
class CasAuthBroker {
  CasAuthBroker._();

  static const Duration defaultResourceBudget = Duration(seconds: 20);
  static final _exchanges = <_ExchangeKey, _ExchangeFlight>{};

  static _CasIdentity _identity() {
    final auth = UnifiedAuthService.instance;
    return (auth.verifiedAccount, auth.sessionRevision, networkGeneration);
  }

  static NetworkEpoch get networkGeneration =>
      CampusNetworkController.instance.epoch;

  static final _casLogin = Uri.https('newca.zjxu.edu.cn', '/cas/login');

  static bool isJwcCmsCallback(Uri uri) =>
      uri.host == 'jwc.zjxu.edu.cn' &&
      uri.userInfo.isEmpty &&
      (uri.scheme == 'https' && uri.port == 443 ||
          uri.scheme == 'http' && uri.port == 80) &&
      uri.path.split(';').first == '/system/resource/code/auth/clogin.jsp';

  /// 完成网关票据兑换，供 API 与 WebView 共用同一业务会话。
  static Future<void> completeGatewayExchange({
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async {
    final result = await _completeExchangeDetailed(
      CasService.webVpnGateway.serviceUrl,
      cancelToken: cancelToken,
      deadline: deadline,
    );
    if (result.isInactive) {
      final error = result.error;
      if (error is CasAuthExpiredException) {
        Error.throwWithStackTrace(
          error,
          result.stackTrace ?? StackTrace.current,
        );
      }
      throw const CasAuthExpiredException();
    }
    if (result.isUnknown) {
      final error = result.error;
      if (error != null) {
        Error.throwWithStackTrace(
          error,
          result.stackTrace ?? StackTrace.current,
        );
      }
      throw TimeoutException('无法确认 WebVPN 网关会话');
    }
  }

  static Future<CasSessionResult> _completeExchangeDetailed(
    String serviceUrl, {
    bool? useWebVpn,
    bool handoffToWebView = false,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) => TraceContext.run(
    () => _joinExchange(
      serviceUrl,
      useWebVpn: useWebVpn,
      handoffToWebView: handoffToWebView,
      cancelToken: cancelToken,
      deadline: deadline,
    ),
  );

  static Future<CasSessionResult> _joinExchange(
    String serviceUrl, {
    bool? useWebVpn,
    required bool handoffToWebView,
    CancelToken? cancelToken,
    DateTime? deadline,
  }) async {
    cancelToken.throwIfCancelled();
    final identity = _identity();
    if (identity.$1 == null) {
      return const CasSessionResult.inactive(stage: 'identity_missing');
    }
    final network = identity.$3;
    network.check();
    final persistence = AuthSessionPersistence.instance;
    final epoch = await persistence.readEpoch(CredentialSessionDomain.unified);
    cancelToken.throwIfCancelled();
    network.check();
    if (_identity() != identity) {
      return CasSessionResult.unknown(
        error: const CasAuthExpiredException(),
        stackTrace: StackTrace.current,
        stage: 'identity_changed',
      );
    }
    if (deadline != null && !DateTime.now().isBefore(deadline)) {
      return CasSessionResult.unknown(
        error: TimeoutException('认证交换已超时'),
        stackTrace: StackTrace.current,
        stage: 'deadline',
      );
    }

    final key = (serviceUrl, useWebVpn, identity, epoch);
    final flight = _exchanges.putIfAbsent(key, () {
      final created = _ExchangeFlight();
      final auth = UnifiedAuthService.instance;
      final detach = network.cancelOnRetirement(created.token);
      void cancelStale() {
        if (_identity() != identity && !created.token.isCancelled) {
          created.token.cancel(const CasAuthExpiredException());
        }
      }

      auth.addListener(cancelStale);
      Future<void> checkCurrent() async {
        final currentEpoch = await persistence.readEpoch(
          CredentialSessionDomain.unified,
        );
        network.check();
        created.token.throwIfCancelled();
        if (_identity() != identity || currentEpoch != epoch) {
          throw const CasAuthExpiredException();
        }
      }

      created.future = network
          .run(
            () => _exchangeDetailed(
              serviceUrl,
              useWebVpn: useWebVpn,
              token: created.token,
              checkCurrent: checkCurrent,
            ),
          )
          .whenComplete(() {
            auth.removeListener(cancelStale);
            detach();
            if (identical(_exchanges[key], created)) _exchanges.remove(key);
          });
      return created;
    });

    flight.waiters++;
    Timer? timer;
    try {
      final timeout = deadline == null ? null : Completer<CasSessionResult>();
      if (deadline != null) {
        timer = Timer(deadline.difference(DateTime.now()), () {
          timeout!.completeError(TimeoutException('认证交换已超时'));
        });
      }
      final result = await Future.any([
        flight.future,
        flight.token.whenCancel.then<CasSessionResult>((error) {
          throw NetworkEpochChanged.from(error) ??
              (error.error is CasAuthExpiredException ? error.error! : error);
        }),
        if (cancelToken != null)
          cancelToken.whenCancel.then<CasSessionResult>((error) => throw error),
        if (timeout != null) timeout.future,
      ]);
      network.check();
      cancelToken.throwIfCancelled();
      if (handoffToWebView &&
          result.error is MobileHallWebViewSsoRequiredException) {
        if (flight.handoffClaimed) {
          return CasSessionResult.unknown(
            error: StateError('服务大厅 SSO 已交给另一个 WebView'),
            stage: 'webview_handoff',
          );
        }
        flight.handoffClaimed = true;
      }
      return _identity() == identity
          ? result
          : CasSessionResult.unknown(
              error: const CasAuthExpiredException(),
              stackTrace: StackTrace.current,
              stage: 'identity_changed',
            );
    } on TimeoutException catch (error, stackTrace) {
      if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
      return CasSessionResult.unknown(
        error: error,
        stackTrace: stackTrace,
        stage: 'deadline',
      );
    } finally {
      timer?.cancel();
      if (--flight.waiters == 0 && identical(_exchanges[key], flight)) {
        _exchanges.remove(key);
        flight.token.cancel('CAS exchange has no waiters');
      }
    }
  }

  static Future<CasSessionResult> _exchangeDetailed(
    String serviceUrl, {
    required bool? useWebVpn,
    required CancelToken token,
    required Future<void> Function() checkCurrent,
  }) async {
    var stage = 'precheck';
    TraceContext.event('cas_exchange_start');
    final account = UnifiedAuthService.instance.verifiedAccount;
    try {
      await checkCurrent();
      final auth = UnifiedAuthService.instance;
      final gateway = serviceUrl == CasService.webVpnGateway.serviceUrl;
      // Reuse the existing fake validator for callers with no HTTP fixture.
      // ignore: invalid_use_of_visible_for_testing_member
      final validator = auth.debugSessionValidator;
      if (validator != null && !gateway) {
        stage = 'validate_session';
        final validated = await validator(serviceUrl);
        await checkCurrent();
        return switch (validated) {
          true => CasSessionResult.active(stage: stage),
          false => CasSessionResult.inactive(stage: stage),
          null => CasSessionResult.unknown(stage: stage),
        };
      }

      if (gateway && debugGetResourceOverride != null) {
        stage = 'gateway_exchange';
        await getResource(
          serviceUrl,
          needsLogin: webVpnGatewayResponseNeedsLogin,
          cancelToken: token,
        );
      } else {
        await AuthRateLimiter.instance.check(
          AuthRecoveryDomain.cas,
          account: auth.verifiedAccount,
        );
        await checkCurrent();
        stage = gateway ? 'gateway_exchange' : 'service_validation';
        final service = Uri.parse(serviceUrl);
        final legacyHttp =
            service.scheme == 'http' &&
            CasService.values.any(
              (registered) => registered.serviceUrl == serviceUrl,
            );
        if ((service.scheme != 'https' && !legacyHttp) ||
            service.host.isEmpty ||
            service.userInfo.isNotEmpty ||
            service.hasFragment ||
            service.queryParametersAll.containsKey('ticket')) {
          throw CasProtocolException('CAS 服务地址无效');
        }
        stage = gateway ? 'gateway_exchange' : 'service_exchange';
        if (gateway) await DioClient.instance.ensureInitialized();
        final shared = gateway ? DioClient.instance.unifiedAuthCookieJar : null;
        final persistence = AuthSessionPersistence.instance;
        final sessionRevision = shared is SharedPersistCookieJar
            ? await persistence.read(CredentialSessionDomain.unified)
            : null;
        final isolated =
            sessionRevision?.active == true &&
                sessionRevision?.account == account
            ? await IsolatedAuthSession.create(
                sourceJar: shared!,
                seedUris: [_casLogin, service],
                template: DioClient.instance.unifiedAuthDio,
              )
            : null;
        await _getResource(
          gateway
              ? serviceUrl
              : _casLogin
                    .replace(queryParameters: {'service': service.toString()})
                    .toString(),
          cancelToken: token,
          needsLogin: gateway ? webVpnGatewayResponseNeedsLogin : null,
          checkCurrent: checkCurrent,
          isolated: isolated,
          serviceExchange: !gateway,
          gatewayExchange: gateway,
          useWebVpn: useWebVpn,
        );
        if (isolated != null) {
          await checkCurrent();
          final published = await persistence.commitWithIsolatedSession(
            CredentialSessionDomain.unified,
            account: account!,
            expectedEpoch: sessionRevision!.epoch,
            session: isolated,
            target: shared!,
            preserveRevision: true,
            cancelToken: token,
          );
          if (published == null) throw const CasAuthExpiredException();
        }
      }
      stage = 'postcheck';
      await checkCurrent();
      TraceContext.event('cas_exchange_end', status: 'success');
      return CasSessionResult.active(stage: stage);
    } on CasAuthExpiredException catch (error, stackTrace) {
      TraceContext.event('cas_exchange_end', status: 'auth_expired');
      try {
        await checkCurrent();
        return CasSessionResult.inactive(
          error: error,
          stackTrace: stackTrace,
          stage: stage,
        );
      } catch (staleError, staleStack) {
        return CasSessionResult.unknown(
          error: staleError,
          stackTrace: staleStack,
          stage: 'stale_check',
        );
      }
    } catch (error, stackTrace) {
      if (error is DioException &&
          error.requestOptions.uri.origin == _casLogin.origin &&
          (isRouteConnectionFailure(error) ||
              (error.response?.statusCode ?? 0) >= 500)) {
        try {
          await checkCurrent();
          await AuthRateLimiter.instance.recordFailure(
            AuthRecoveryDomain.cas,
            account: account,
            reason: 'cas_exchange_transport',
            failureKind: AuthFailureClassifier.fromTransport(error),
          );
        } catch (staleError, staleStack) {
          return CasSessionResult.unknown(
            error: staleError,
            stackTrace: staleStack,
            stage: 'stale_check',
          );
        }
      }
      return CasSessionResult.unknown(
        error: error,
        stackTrace: stackTrace,
        stage: stage,
      );
    }
  }

  static bool webVpnGatewayResponseNeedsLogin(Response<List<int>> response) =>
      login_detection.isWebVpnGatewayLoginBounce(
        response.realUri.toString(),
        utf8.decode(response.data ?? const [], allowMalformed: true),
      );

  /// 用统一认证 CookieJar 获取资源，逐跳兑换 ticket 并保存业务 Cookie。
  /// 不提交凭据、不调用 WebView，也不因单个业务失败清除全局 CAS 状态。
  /// [dio] 仅用于注入测试传输；生产调用使用共享 unifiedAuthDio。
  ///
  /// [timeout] 是整条跳转链的总预算（默认 20s）。到期会 cancel 底层
  /// Dio 请求，而不是只丢弃 Future。[cancelToken] 贯穿每跳，调用方可
  /// 在 dispose 时取消。调用方已选好的 [resourceUrl] 原样跟随；本入口
  /// 不做业务 WebVPN 回退。
  ///
  /// [stopAtRedirect] 可选：某一跳 3xx 的解析后 Location 命中时，直接返回
  /// 该 3xx 响应（调用方自行读 `location` 头），不再跟随。此请求链仅归
  /// 发起者，调用方须在同一操作中处理一次性参数与选路改写。
  @visibleForTesting
  static Future<Response<List<int>>> Function(
    String resourceUrl, {
    Dio? dio,
    bool Function(Response<List<int>>)? needsLogin,
    CancelToken? cancelToken,
    Duration? timeout,
    DateTime? deadline,
  })?
  debugGetResourceOverride;

  static Future<Response<List<int>>> getResource(
    String resourceUrl, {
    Dio? dio,
    bool Function(Response<List<int>>)? needsLogin,
    CancelToken? cancelToken,
    Duration timeout = defaultResourceBudget,
    DateTime? deadline,
    bool Function(Uri nextLocation)? stopAtRedirect,
  }) async {
    final override = debugGetResourceOverride;
    if (override != null) {
      return override(
        resourceUrl,
        dio: dio,
        needsLogin: needsLogin,
        cancelToken: cancelToken,
        timeout: timeout,
        deadline: deadline,
      );
    }
    return _getResource(
      resourceUrl,
      dio: dio,
      needsLogin: needsLogin,
      cancelToken: cancelToken,
      timeout: timeout,
      deadline: deadline,
      stopAtRedirect: stopAtRedirect,
    );
  }

  static Future<Response<List<int>>> _getResource(
    String resourceUrl, {
    Dio? dio,
    bool Function(Response<List<int>>)? needsLogin,
    CancelToken? cancelToken,
    Duration timeout = defaultResourceBudget,
    DateTime? deadline,
    bool Function(Uri)? stopAtRedirect,
    Future<void> Function()? checkCurrent,
    IsolatedAuthSession? isolated,
    bool serviceExchange = false,
    bool gatewayExchange = false,
    bool? useWebVpn,
  }) async {
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    if (dio == null) await DioClient.instance.ensureInitialized();
    epoch.check();
    final client = dio ?? DioClient.instance.unifiedAuthDio;
    Future<List<Cookie>> cookiesAt(Uri uri) =>
        isolated?.cookiesForRequest(uri) ??
        DioClient.instance.unifiedAuthCookieJar.loadForRequest(uri);
    final resource = Uri.parse(resourceUrl);
    final expectedService = serviceExchange
        ? Uri.parse(resource.queryParameters['service']!)
        : gatewayExchange
        ? resource
        : null;
    final isYddExchange =
        expectedService?.toString() == CasService.ydd.serviceUrl;
    final isJwcResource =
        expectedService == null &&
        resource.host == 'jwc.zjxu.edu.cn' &&
        !isJwcCmsCallback(resource);
    var current = resource;
    var completedCasExchange = false;
    var retriedResource = false;
    final serviceCookies = <(String, String)>{};
    final visited = <Uri>{};
    final sentTickets = <String>{};
    Uri? pendingTicketUpgrade;
    final localDeadline = DateTime.now().add(timeout);
    final budgetEnds = deadline != null && deadline.isBefore(localDeadline)
        ? deadline
        : localDeadline;
    final token = CancelToken();
    var settled = false;
    cancelToken.throwIfCancelled();
    void cancel(DioException error) {
      if (!settled) token.cancel(error.error ?? error);
    }

    final queryToken = CampusQueryOperation.current?.token;
    queryToken.throwIfCancelled();
    unawaited(cancelToken?.whenCancel.then(cancel));
    unawaited(queryToken?.whenCancel.then(cancel));
    final detach = epoch.cancelOnRetirement(token);
    Timer? budgetTimer;
    if (!token.isCancelled) {
      final remaining = budgetEnds.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        token.cancel('resource budget exceeded');
      } else {
        budgetTimer = Timer(remaining, () {
          if (!token.isCancelled) token.cancel('resource budget exceeded');
        });
      }
    }
    try {
      for (var hop = 0; hop < 16; hop++) {
        epoch.check();
        if (checkCurrent != null) await checkCurrent();
        epoch.check();
        token.throwIfCancelled();
        // WebVPN 的 CAS 代理域（无论 /http/ 还是 /https/ 前缀）都没有 newca 的
        // SSO Cookie；回到真实 CAS 域，保留网关提供的 service 参数，再由其
        // 回调建立 WebVPN 会话。
        if (_isWebVpnProxiedCasLoginUri(current)) {
          current = Uri.https(
            'newca.zjxu.edu.cn',
            '/cas/login',
          ).replace(query: current.query);
        }
        current = AcademicCasSsoAdapter.upgradeAcademicHttpToHttps(current);
        if (!serviceExchange &&
            !gatewayExchange &&
            completedCasExchange &&
            current == resource &&
            !retriedResource) {
          retriedResource = true;
          visited.remove(current.removeFragment());
        }
        if (!visited.add(current.removeFragment())) {
          // CMS can return to a ticketless callback after updating cookies.
          // Check the original resource once without resending the callback.
          if (isJwcResource &&
              completedCasExchange &&
              !retriedResource &&
              isJwcCmsCallback(current) &&
              !current.queryParametersAll.containsKey('ticket')) {
            retriedResource = true;
            visited.remove(resource.removeFragment());
            current = resource;
            continue;
          }
          throw CasProtocolException('认证重定向成环');
        }
        final issuing = isUnifiedAuthLoginEntryUrl(current.toString());
        if (issuing && expectedService == null) {
          await AuthRateLimiter.instance.check(
            AuthRecoveryDomain.cas,
            account: UnifiedAuthService.instance.verifiedAccount,
          );
          token.throwIfCancelled();
        }
        if (expectedService != null &&
            issuing &&
            (current.origin != _casLogin.origin ||
                current.userInfo.isNotEmpty ||
                current.queryParametersAll['service']?.length != 1 ||
                current.queryParameters['service'] !=
                    expectedService.toString())) {
          throw CasProtocolException('CAS 签票入口与请求的服务不匹配');
        }
        final currentTicket = current.queryParameters['ticket'];
        final followsTicketUpgrade = current == pendingTicketUpgrade;
        pendingTicketUpgrade = null;
        if (currentTicket != null &&
            currentTicket.isNotEmpty &&
            !sentTickets.add(currentTicket) &&
            !followsTicketUpgrade) {
          throw CasProtocolException('认证回调票据重复');
        }
        Future<Response<List<int>>> getHop(
          Dio transport,
          CancelToken requestToken,
        ) => epoch.run(
          () => transport.getUri<List<int>>(
            current,
            cancelToken: requestToken,
            options: Options(
              responseType: ResponseType.bytes,
              followRedirects: false,
              validateStatus: (status) =>
                  status != null &&
                  ((status >= 200 && status < 400) ||
                      (serviceExchange &&
                          hop == 0 &&
                          (status == 401 || status == 901))),
            ),
          ),
        );
        final Response<List<int>> response;
        try {
          response = isolated != null
              ? await isolated.send<List<int>>(
                  label: 'WebVPN gateway',
                  request: getHop,
                  cancelToken: token,
                )
              : serviceExchange && hop == 0
              ? await sendWithSystemProxyFallback(
                  primary: client,
                  createFallback: () => createSystemProxyFallbackDio(
                    template: client,
                    jar: DioClient.instance.unifiedAuthCookieJar,
                    responseOriginOnly: true,
                  ),
                  label: '统一认证服务交换',
                  request: getHop,
                  cancelToken: token,
                )
              : await getHop(client, token);
        } on DioException catch (error) {
          if (NetworkEpochChanged.from(error) case final change?) throw change;
          epoch.check();
          if (issuing || gatewayExchange || current.host == WebVpnRoutes.host) {
            await AuthRateLimiter.instance.enforceResponseRateLimit(
              error.response,
              domain: AuthRecoveryDomain.cas,
              account: UnifiedAuthService.instance.verifiedAccount,
              origin: AuthRequestOrigin.automatic,
              stage: 'cas_exchange',
            );
          }
          rethrow;
        }
        epoch.check();
        token.throwIfCancelled();
        if (checkCurrent != null) await checkCurrent();
        epoch.check();
        final status = response.statusCode ?? 0;
        if (gatewayExchange &&
            current.host == WebVpnRoutes.host &&
            (status >= 500 ||
                status == 200 && webVpnGatewayResponseNeedsLogin(response))) {
          throw RouteFailure(RouteFailureReason.webVpnGatewayFailed);
        }
        final location = response.headers.value('location');
        if (expectedService != null &&
            !issuing &&
            _isServiceLanding(current, expectedService)) {
          _collectResponseCookies(
            serviceCookies,
            response,
            requiredPrefix: gatewayExchange ? 'wengine_vpn_ticket' : null,
          );
        }
        if ([301, 302, 303, 307, 308].contains(status)) {
          if (location == null || location.isEmpty) {
            throw CasProtocolException('认证重定向缺少目标地址');
          }
          // 必须访问 CAS 登录入口：已有 SSO Cookie 时它会直接签发 ticket。
          // 不能仅凭 URL 含 /cas/login 就判定会话已失效。
          completedCasExchange |= issuing;
          var next = current.resolve(location);
          if ((next.scheme != 'http' && next.scheme != 'https') ||
              next.userInfo.isNotEmpty) {
            throw CasProtocolException('认证重定向协议不受支持');
          }
          final tickets = next.queryParametersAll['ticket'];
          if (!followsTicketUpgrade &&
              currentTicket != null &&
              currentTicket.startsWith('ST-') &&
              current.queryParametersAll['ticket']?.length == 1 &&
              (response.headers['set-cookie']?.isEmpty ?? true) &&
              _isTicketTransportUpgrade(current, next)) {
            pendingTicketUpgrade = next;
          }
          // 网关可能记住携带旧业务票据的地址。网关已放行时不请求该地址。
          if (gatewayExchange &&
              current.origin == expectedService!.origin &&
              next.origin == expectedService.origin &&
              next.userInfo.isEmpty &&
              !_isWebVpnProxiedCasLoginUri(next) &&
              (next.path.startsWith('/http/') ||
                  next.path.startsWith('/https/')) &&
              (await cookiesAt(current)).any(
                (cookie) =>
                    cookie.name.startsWith('wengine_vpn_ticket') &&
                    cookie.value.isNotEmpty,
              )) {
            return response;
          }
          final isMobileHallSsoHandoff =
              isYddExchange &&
              !issuing &&
              _isServiceCallback(current, expectedService!) &&
              _isMobileHallSsoLanding(next);
          if (isMobileHallSsoHandoff) {
            final parameters = next.queryParametersAll;
            // The browser forwards device and key as supplied by the server.
            if (next.hasFragment ||
                tickets != null ||
                !const ['username', 'sysDate', 'verify', 'services'].every(
                  (name) => switch (parameters[name]) {
                    [final value] => value.trim().isNotEmpty,
                    _ => false,
                  },
                ) ||
                (parameters['device']?.length ?? 0) > 1 ||
                (parameters['key']?.length ?? 0) > 1) {
              throw CasProtocolException('服务大厅 SSO 跳转参数不完整或有歧义');
            }
          }
          if (issuing && expectedService != null && tickets == null) {
            if (login_detection.isCasLoginUrl(next.toString())) {
              throw CasProtocolException('CAS 登录跳转未确认主会话状态');
            }
            // A ticketless redirect to the registered callback can reuse an
            // existing session. It still needs positive response evidence.
            if (!_isServiceCallback(next, expectedService)) {
              throw CasProtocolException('CAS 未返回已认证回调');
            }
          }
          if (serviceExchange &&
              login_detection.classifyLoginUrl(next.toString()) != null) {
            throw CasProtocolException('CAS 回调未建立业务会话');
          }
          if (serviceExchange && expectedService != null && useWebVpn != null) {
            final routedOrigin = isYddExchange
                ? _mobileHallHttpsRoot
                : AcademicCasSsoAdapter.upgradeAcademicHttpToHttps(
                    expectedService,
                  );
            if (useWebVpn && next.origin == routedOrigin.origin) {
              next = Uri.parse(WebVpnRoutes.buildProxyUrl(next.toString()));
            } else if (!useWebVpn &&
                (isYddExchange
                    ? _isMobileHallUri(next) &&
                          next.origin != routedOrigin.origin
                    : WebVpnRoutes.isProxyUrlForOrigin(
                        routedOrigin,
                        next.toString(),
                      ))) {
              throw const CasWebVpnRedirectException();
            }
          }
          if (expectedService != null &&
              tickets != null &&
              (!issuing ||
                  tickets.length != 1 ||
                  !urlHasCasTicket(next.toString()) ||
                  !_isServiceCallback(next, expectedService)) &&
              next != pendingTicketUpgrade) {
            throw CasProtocolException('CAS 票据回调与请求的服务不匹配');
          }
          if (isMobileHallSsoHandoff) {
            throw MobileHallWebViewSsoRequiredException(next);
          }
          // 调用方只需要某一跳的 Location（如业务回调把一次性 tokenId 放在
          // 重定向里）：命中即原样返回该 3xx 响应，不再请求下一跳，避免
          // 额外消费 ticket / 一次性参数。
          if (stopAtRedirect?.call(next) ?? false) return response;
          current = next;
          continue;
        }
        final html = utf8.decode(
          response.data ?? const [],
          allowMalformed: true,
        );
        if (serviceExchange && hop == 0) {
          if (confirmsCasSessionRejection(response, html) ||
              (status == 200 &&
                  isUnifiedAuthLoginEntryUrl(current.toString()) &&
                  looksLikeUnifiedAuthLoginHtml(html))) {
            throw const CasAuthExpiredException();
          }
          throw CasProtocolException('CAS 未返回已认证回调');
        }
        if (expectedService != null && status != 200 && status != 204) {
          throw CasProtocolException('认证回调未返回成功响应');
        }
        final loginRequired =
            needsLogin?.call(response) ??
            (serviceExchange
                ? login_detection.classifyLoginExchange(
                        realUrl: current.toString(),
                        html: html,
                      ) !=
                      null
                : isCasLoginExchange(realUrl: current.toString(), html: html));
        if (loginRequired) {
          if (serviceExchange || gatewayExchange) {
            if (confirmsCasSessionRejection(response, html) ||
                (serviceExchange &&
                    status == 200 &&
                    isUnifiedAuthLoginEntryUrl(current.toString()) &&
                    looksLikeUnifiedAuthLoginHtml(html))) {
              throw const CasAuthExpiredException();
            }
            throw CasProtocolException('CAS 回调未建立业务会话');
          }
          throw const CasAuthExpiredException();
        }
        if (expectedService != null) {
          final saved = await cookiesAt(current);
          epoch.check();
          final hasSessionEvidence = saved.any(
            (cookie) =>
                cookie.value.isNotEmpty &&
                (gatewayExchange
                    ? cookie.name.startsWith('wengine_vpn_ticket')
                    : serviceCookies.contains((cookie.name, cookie.value))),
          );
          if (!hasSessionEvidence ||
              !_isServiceLanding(current, expectedService) ||
              isYddExchange) {
            throw CasProtocolException('认证回调未确认业务会话');
          }
        }
        // CMS 回调可能返回 200 + JS location.href。HTTP 层不执行脚本：
        // Cookie 已落盘后重取原资源，业务解析器不会收到回调占位页面。
        if (!serviceExchange &&
            !gatewayExchange &&
            (completedCasExchange ||
                (isJwcResource && isJwcCmsCallback(current))) &&
            current != resource &&
            !retriedResource) {
          retriedResource = true;
          visited.remove(resource.removeFragment());
          current = resource;
          continue;
        }
        return response;
      }
      throw CasProtocolException('认证重定向次数超限');
    } finally {
      settled = true;
      detach();
      budgetTimer?.cancel();
    }
  }

  static bool _isTicketTransportUpgrade(Uri from, Uri to) {
    if (from.host != to.host ||
        from.query != to.query ||
        from.userInfo.isNotEmpty ||
        to.userInfo.isNotEmpty ||
        from.hasFragment ||
        to.hasFragment) {
      return false;
    }
    if (from.scheme == 'http' && to.scheme == 'https') {
      return from.path == to.path &&
          (from.port == to.port || (from.port == 80 && to.port == 443));
    }
    if (from.host != WebVpnRoutes.host ||
        from.scheme != 'https' ||
        to.scheme != 'https' ||
        from.port != 443 ||
        to.port != 443) {
      return false;
    }
    return RegExp(r'^/http(?:-\d+)?/[^/]+/').hasMatch(from.path) &&
        to.path == from.path.replaceFirst('/http', '/https');
  }

  static bool _isServiceCallback(Uri next, Uri expected) {
    if (next.userInfo.isNotEmpty || next.hasFragment) return false;
    next = AcademicCasSsoAdapter.upgradeAcademicHttpToHttps(next);
    expected = AcademicCasSsoAdapter.upgradeAcademicHttpToHttps(expected);
    final wrapped = Uri.parse(
      WebVpnCompat.instance.buildProxyUrl(expected.toString()),
    );
    for (final endpoint in [expected, wrapped]) {
      if (next.origin != endpoint.origin || next.path != endpoint.path) {
        continue;
      }
      if (endpoint.queryParametersAll.entries.every(
        (entry) => listEquals(next.queryParametersAll[entry.key], entry.value),
      )) {
        return true;
      }
    }
    return false;
  }

  static final Uri _mobileHallHttpsRoot = Uri.https(
    'mobilehall.zjxu.edu.cn',
    '/',
  );

  static String? _mobileHallInnerPath(Uri uri) {
    if (uri.userInfo.isNotEmpty) return null;
    final host = uri.host.toLowerCase();
    final scheme = uri.scheme.toLowerCase();
    if (host == 'mobilehall.zjxu.edu.cn' &&
        scheme == 'https' &&
        (!uri.hasPort || uri.port == 443)) {
      return uri.path.isEmpty ? '/' : uri.path.toLowerCase();
    }
    for (final origin in [
      _mobileHallHttpsRoot,
      _mobileHallHttpsRoot.replace(scheme: 'http'),
    ]) {
      if (!WebVpnRoutes.isProxyUrlForOrigin(origin, uri.toString())) continue;
      final prefixPath = Uri.parse(WebVpnRoutes.buildProxyUrl(origin.origin))
          .path;
      var rest = uri.path.substring(prefixPath.length).toLowerCase();
      while (rest.startsWith('//')) {
        rest = rest.substring(1);
      }
      return rest.isEmpty ? '/' : rest;
    }
    return null;
  }

  static bool _isMobileHallUri(Uri uri) => _mobileHallInnerPath(uri) != null;

  static bool _isMobileHallSsoLanding(Uri uri) {
    final inner = _mobileHallInnerPath(uri);
    if (inner == null) return false;
    final clean = inner.split(';').first;
    return clean == '/mportal/start/ssologin.html';
  }

  static bool _isServiceLanding(Uri current, Uri expected) {
    if (current.userInfo.isNotEmpty) return false;
    expected = AcademicCasSsoAdapter.upgradeAcademicHttpToHttps(expected);
    if (current.origin == expected.origin) return true;
    if (expected.toString() == CasService.ydd.serviceUrl &&
        _isMobileHallUri(current)) {
      return true;
    }
    final root = expected.replace(path: '/');
    final wrapped = Uri.parse(
      WebVpnCompat.instance.buildProxyUrl(root.toString()),
    );
    return current.origin == wrapped.origin &&
        current.path.startsWith(wrapped.path);
  }

  static void _collectResponseCookies(
    Set<(String, String)> cookies,
    Response<List<int>> response, {
    String? requiredPrefix,
  }) async {
    final now = DateTime.now();
    for (final header in response.headers['set-cookie'] ?? const <String>[]) {
      try {
        final cookie = Cookie.fromSetCookieValue(header);
        if ((requiredPrefix != null &&
                !cookie.name.startsWith(requiredPrefix)) ||
            cookie.value.isEmpty ||
            (cookie.maxAge ?? 1) <= 0 ||
            !(cookie.expires?.isAfter(now) ?? true)) {
          continue;
        }
        cookies.add((cookie.name, cookie.value));
      } on FormatException {
        continue;
      }
    }
  }

  static bool _isWebVpnProxiedCasLoginUri(Uri uri) {
    if (uri.host.toLowerCase() != 'webvpn.zjxu.edu.cn') return false;
    final segments = uri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (segments.length != 4) return false;
    final proto = segments[0].toLowerCase();
    return (proto == 'http' || proto == 'https') &&
        segments[1].isNotEmpty &&
        segments[2].toLowerCase() == 'cas' &&
        segments[3].toLowerCase() == 'login';
  }

  /// 判定一次 HTTP 交换是否命中统一认证登录页/登录跳转。
  ///
  /// 判据唯一实现在 `login_page_detection.dart` 的 [isCasLoginExchange]：依次检查
  /// 最终落地 URL、302/303 的 location（相对 [requestUri] 解析）、响应体 HTML，
  /// 同时识别 WebVPN 代理形态的登录页。[html] 传 null 时跳过响应体检查（调用方
  /// 需要先行解码或做业务侧前置判断时使用，如 sjjx 的列表页预检）。
  static bool isCasLoginExchange({
    String? realUrl,
    int? statusCode,
    String? location,
    Uri? requestUri,
    String? html,
  }) => login_detection.isCasLoginExchange(
    realUrl: realUrl,
    statusCode: statusCode,
    location: location,
    requestUri: requestUri,
    html: html,
  );
}

/// `ssoLogin.html` only forwards to the SPA. The SPA POSTs `sys/openSsoLogin`
/// under `/mportalng`, stores the returned `access_token` via layui sessionData, and
/// adds it to subsequent API requests. Business readiness requires an API
/// response that confirms the server accepts that session.
class MobileHallWebViewSsoRequiredException implements Exception {
  const MobileHallWebViewSsoRequiredException(this.handoff);

  final Uri handoff;

  @override
  String toString() => '服务大厅 SSO 需要在 WebView 执行，HTTP 无法确认业务会话';
}

class CasWebVpnRedirectException implements Exception {
  const CasWebVpnRedirectException();

  @override
  String toString() => '学校服务已改道至 WebVPN';
}

/// 统一认证会话失效的统一异常。
///
/// CAS 域业务不再各自定义 `XxxAuthExpiredException`；页面层捕获后引导
/// 用户走统一认证登录弹窗即可。
class CasAuthExpiredException implements Exception, SessionExpiredFailure {
  const CasAuthExpiredException([this.message = '统一认证登录已失效，请重新登录']);

  final String message;

  @override
  String toString() => message;
}

/// An exchange reached an invalid protocol state without proving auth expiry.
class CasProtocolException extends StateError {
  CasProtocolException(super.message);
}
