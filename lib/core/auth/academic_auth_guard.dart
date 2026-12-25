import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../academic/academic_exceptions.dart';
import '../logging/app_logger.dart';
import '../network/campus_network_controller.dart';
import '../network/campus_query_operation.dart';
import '../network/network_epoch.dart';
import '../network/route_failure.dart';
import '../network/webvpn_compat.dart';
import 'academic_cas_sso_adapter.dart';
import 'academic_request_identity.dart';
import 'auth_failure.dart';
import 'auth_expiry_notifier.dart';
import 'auth_recovery_state_store.dart';
import 'auth_session_persistence.dart';
import 'connect_mode_resolver.dart';
import 'automatic_login.dart';
import 'cas_auth_broker.dart';
import 'credential_store.dart';
import 'login_page_detection.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// 教务会话过期时由 [AcademicAuthGuard] 抛出的统一异常。
class AcademicAuthExpiredException implements Exception, SessionExpiredFailure {
  const AcademicAuthExpiredException({this.automaticLoginPaused = false});

  /// 自动登录是否已暂停（身份失败累计达阈值）。为 true 时 UI 应提示用户手动
  /// 登录一次；默认 false 表示普通会话过期。
  final bool automaticLoginPaused;

  @override
  String toString() =>
      automaticLoginPaused ? '自动登录已暂停，请手动登录一次' : '登录状态已过期，请重新登录';
}

/// 调用方传入自定义过期异常时，[AutomaticLoginOutcome.manualRequired] 走本
/// 类型：它仍是 [AcademicAuthExpiredException] 子类，下游
/// `on AcademicAuthExpiredException` 依旧命中，同时让 UI 能按类型区分
/// 「需手动登录」。
class AcademicAuthManualLoginRequiredException
    extends AcademicAuthExpiredException {
  const AcademicAuthManualLoginRequiredException()
    : super(automaticLoginPaused: true);
}

/// 恢复正在退避或等待人工验证码；保留同账号最后一次成功数据。
class AcademicAuthRecoveryPendingException
    extends AcademicAuthExpiredException {
  const AcademicAuthRecoveryPendingException({
    this.kind,
    this.rateLimit,
    this.reason,
  });

  final AuthFailureKind? kind;
  final AuthRateLimitException? rateLimit;
  final String? reason;

  Duration? get retryAfter => rateLimit?.retryAfter;

  @override
  String toString() => '正在恢复教务登录，稍后自动重试';
}

/// 与响应一起返回的身份凭据，只允许原会话或本次恢复的真实 receipt。
class AcademicGuardedResponse<T> {
  const AcademicGuardedResponse({
    required this.response,
    required this.account,
    required this.revision,
    required this.epoch,
    required this.networkEpoch,
  });

  final Response<T> response;
  final String? account;
  final int revision;
  final int? epoch;
  final NetworkEpoch networkEpoch;

  AcademicSession? get session {
    final owner = account;
    final durableEpoch = epoch;
    if (owner == null || durableEpoch == null || durableEpoch < 0) return null;
    return (owner: owner, revision: revision, epoch: durableEpoch);
  }
}

class _RecoveryLease {
  const _RecoveryLease(this.account, this.revision, this.epoch);
  final String? account;
  final int revision;
  final int? epoch;

  AcademicSession? get session {
    final owner = account;
    final durableEpoch = epoch;
    if (owner == null || durableEpoch == null || durableEpoch < 0) return null;
    return (owner: owner, revision: revision, epoch: durableEpoch);
  }
}

/// 封装教务业务请求的「认证过期识别 + CAS 静默换票恢复 + 自动重试一次」链路。
///
class AcademicAuthGuard {
  const AcademicAuthGuard._();

  static final _recoveries = <Object, Future<_RecoveryLease>>{};
  static final _routeDecisions = <Object, Future<RouteFailureReason?>>{};
  static final _academicRoute = Uri.parse(
    ZhengfangAuth.directAcademicServiceUrl,
  );
  static final _routes = ConnectModeResolver.instance;

  @visibleForTesting
  static DateTime Function() debugNow = DateTime.now;
  static DateTime now() => debugNow();

  static Object _stickyNetworkKey() => (
    AcademicCasSsoAdapter.instance.networkGeneration,
    CasAuthBroker.networkGeneration,
  );

  static void _clearRouteIfCurrent(Object key) {
    _routes.forgetObservation(_academicRoute, owner: key);
  }

  /// 清除直连改道 WebVPN 的路由粘性缓存（如网络切换或测试重置）。
  static void clearRouteStickiness() {
    _routes.forgetObservation(_academicRoute);
  }

  /// 测试注入：替换静默自动登录动作（默认走 [AutomaticLoginService.instance]）。
  @visibleForTesting
  static Future<AutomaticLoginOutcome> Function(
    AuthRecoveryDomain domain, {
    String? expectedAccount,
  })?
  debugAutomaticLoginOverride;

  /// 测试注入（带 receipt）：优先于 [debugAutomaticLoginOverride]。
  @visibleForTesting
  static Future<AutomaticLoginAttemptResult> Function(
    AuthRecoveryDomain domain, {
    String? expectedAccount,
  })?
  debugAutomaticLoginReceiptOverride;

  /// 判断响应是否命中教务认证过期（901 / 401 / 明确登录跳转 / 严格登录 HTML）。
  ///
  /// 单独 403、未知重定向与网络传输异常均不视为登录态过期。
  static bool isAuthExpiredResponse<T>(Response<T>? response) {
    if (response == null) return false;
    final code = response.statusCode ?? 0;
    if (code == 307 &&
        WebVpnCompat.isAcademicProxy(response.requestOptions.uri)) {
      final location = response.headers.value('location');
      final target = location == null ? null : Uri.tryParse(location);
      return target != null &&
          classifyLoginUrl(
                response.requestOptions.uri.resolveUri(target).toString(),
              ) !=
              null;
    }
    if (code == 901 || code == 401) return true;
    if (code == 302 || code == 303) {
      return classifyLoginExchange(
            statusCode: code,
            location: response.headers.value('location'),
            requestUri: response.requestOptions.uri,
          ) !=
          null;
    }
    if (code == 200) {
      final data = response.data;
      if (data is String && looksLikeZhengfangLoginHtml(data)) return true;
    }
    return false;
  }

  /// 主动验证当前教务会话；服务端明确拒绝时复用既有恢复链静默重建。
  ///
  /// 返回 true 表示会话当前健康或已在本次调用中恢复；false 表示网络/协议
  /// 无法下结论，或恢复仍在退避/需要用户处理。网络不确定绝不撤销会话。
  static Future<bool> ensureSessionHealthy({
    String caller = 'session_continuity',
  }) async {
    final auth = ZhengfangAuth.instance;
    if (!auth.isLoggedIn) return true;

    final network = CampusNetworkController.instance.operationEpoch;
    network.check();
    final revision = auth.sessionRevision;
    final account = auth.currentStudentId;
    final epoch = await _knownEpoch(account);
    final start = _RecoveryLease(account, revision, epoch);

    bool? validated;
    try {
      validated = await auth.validateSession(
        revokeOnInvalid: false,
        caller: caller,
        propagateBackpressure: true,
      );
    } catch (error, stackTrace) {
      network.allowFailureTranslation(error, stackTrace);
      if (AuthFailureClassifier.fromTransport(error) ==
          AuthFailureKind.localBackpressure) {
        return false;
      }
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务会话主动校验异常',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
    if (!await _leaseIsCurrent(start)) return false;
    if (validated != false) return validated == true;

    final key = (
      account,
      revision,
      epoch,
      UnifiedAuthService.instance.sessionRevision,
      _stickyNetworkKey(),
    );
    final pending = _recoveries.putIfAbsent(
      key,
      () => network.run(
        () => _recover(
          start,
          const AcademicAuthExpiredException(),
          skipInitialValidation: true,
        ),
      ),
    );
    try {
      final recovered = await pending;
      return await _leaseIsCurrent(recovered);
    } on AcademicAuthRecoveryPendingException {
      return false;
    } on AcademicAuthExpiredException {
      return false;
    } finally {
      if (identical(_recoveries[key], pending)) _recoveries.remove(key);
    }
  }

  /// 检查教务接口响应是否包含服务异常或非预期的外部重定向（不做 WebVPN 改道）。
  static RouteFailure? responseRouteFailure(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    final uri = response.requestOptions.uri;
    final location = response.headers.value('location') ?? '';
    if (status >= 300 && status < 400 && status != 304) {
      final parsed = Uri.tryParse(location.trim());
      if (parsed != null) {
        final target = uri.resolveUri(parsed);
        final sameHost = target.host.toLowerCase() == uri.host.toLowerCase();
        if (!sameHost && !isUnifiedAuthLoginEntryUrl(target.toString())) {
          AppLogger.instance.network(
            LogLevel.warn,
            '教务请求未知重定向 host=${target.host}',
          );
          return RouteFailure(RouteFailureReason.unknownRedirect);
        }
      }
    }
    final data = response.data;
    final code = data is Map ? data['code']?.toString() : null;
    if (status >= 500 && status < 600 || code == 'ERR4998') {
      AppLogger.instance.network(
        LogLevel.warn,
        '教务服务错误 status=$status${code == 'ERR4998' ? ' code=$code' : ''} at ${uri.host}',
      );
      return RouteFailure(RouteFailureReason.schoolBackendError);
    }
    return null;
  }

  static Future<Response<T>> guardRequest<T>({
    required Future<Response<T>> Function() request,
    Object authExpiredException = const AcademicAuthExpiredException(),
  }) async => (await guardWithSession<T>(
    request: request,
    authExpiredException: authExpiredException,
  )).response;

  /// 只读教务查询守卫，保留换票恢复后的身份 receipt。
  static Future<AcademicGuardedResponse<T>> guardRoutedQuery<T>({
    required String owner,
    required Future<Response<T>> Function(ZhengfangMode mode) request,
    required Object authExpiredException,
    AcademicSession? expectedSession,
    bool replayOnNetworkChange = false,
  }) async {
    if (replayOnNetworkChange) {
      return CampusQueryOperation.read(
        () => guardRoutedQuery(
          owner: owner,
          request: request,
          authExpiredException: authExpiredException,
          expectedSession: expectedSession,
        ),
        clock: debugNow,
      );
    }
    final auth = ZhengfangAuth.instance;
    if (auth.verifiedStudentId != owner) throw authExpiredException;
    if (expectedSession != null &&
        (expectedSession.owner != owner ||
            await withCurrentAcademicSession(
                  expectedSession,
                  () async => true,
                ) !=
                true)) {
      throw authExpiredException;
    }
    return _guard<T>(
      authExpiredException: authExpiredException,
      expectedSession: expectedSession,
      request: (_) => queryDirectFirst(request, authExpiredException),
    );
  }

  /// 仅用于可重放的只读查询。未命中直连改道 WebVPN 粘性缓存时从直连开始；
  /// 一旦在同一网络代次与 TTL 内观察到 `jwzx` 302/307 改道到 WebVPN，
  /// 后续查询直接走 WebVPN，避免连续请求反复触发直连 302 风暴。
  static Future<Response<T>> queryDirectFirst<T>(
    Future<Response<T>> Function(ZhengfangMode) request,
    Object expired,
  ) async {
    final identity = currentAcademicIdentity;
    final unified = UnifiedAuthService.instance;
    final revision = unified.sessionRevision;
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    final dispatchedNetworkKey = _stickyNetworkKey();
    final routeKey = (dispatchedNetworkKey, identity, revision);
    bool dispatchStillCurrent() {
      epoch.check();
      return dispatchedNetworkKey == _stickyNetworkKey() &&
          revision == unified.sessionRevision &&
          identity == currentAcademicIdentity;
    }

    bool current() => unified.isLoggedIn && dispatchStillCurrent();

    final pending = _routeDecisions[routeKey];
    if (pending != null) {
      final failure = await pending;
      if (!dispatchStillCurrent()) throw expired;
      if (failure != null) throw RouteFailure(failure);
    }
    final mode = _routes.observedMode(
      _academicRoute,
      owner: routeKey,
      now: debugNow(),
    );
    if (mode != ZhengfangMode.webVpn) {
      // One read-only query observes the route. Waiters still fetch their own data.
      final decision = mode == null && pending == null
          ? Completer<RouteFailureReason?>()
          : null;
      RouteFailureReason? routeFailure;
      if (decision != null) _routeDecisions[routeKey] = decision.future;
      try {
        final first = await _safeRequest(() => request(ZhengfangMode.direct));
        if (!dispatchStillCurrent()) throw expired;
        if (first.statusCode == 429 || first.statusCode == 503) {
          routeFailure = RouteFailureReason.schoolBackendError;
        }
        if (!WebVpnCompat.requiresAcademicProxy(
          first.requestOptions.uri,
          first.statusCode,
          first.headers.value('location'),
        )) {
          if (decision != null &&
              first.statusCode == 200 &&
              !isAuthExpiredResponse(first)) {
            _routes.recordBusinessMode(
              _academicRoute,
              ZhengfangMode.direct,
              routeKey,
              debugNow(),
            );
          }
          return first;
        }
        if (current()) {
          _routes.recordBusinessMode(
            _academicRoute,
            ZhengfangMode.webVpn,
            routeKey,
            debugNow(),
          );
        }
      } on DioException catch (error, stack) {
        epoch.allowFailureTranslation(error, stack);
        if (isRouteConnectionFailure(error)) {
          routeFailure = RouteFailureReason.connectionFailed;
        } else if (error.response?.statusCode == 429 ||
            error.response?.statusCode == 503) {
          routeFailure = RouteFailureReason.schoolBackendError;
        }
        rethrow;
      } finally {
        if (routeFailure != null) _clearRouteIfCurrent(routeKey);
        if (decision != null) {
          _routeDecisions.remove(routeKey);
          decision.complete(routeFailure);
        }
      }
    }

    if (!current()) throw expired;
    if (mode != ZhengfangMode.webVpn &&
        CampusQueryOperation.current?.claim(CampusQueryReplay.route) == false) {
      // 路由重放预算耗尽不是网关故障：按有界恢复语义交还调用方。
      throw const AcademicAuthRecoveryPendingException(
        reason: 'route_replay_budget_exhausted',
      );
    }
    final adapter = AcademicCasSsoAdapter.instance;
    if (adapter.hasVerifiedProxySession) {
      try {
        final response = await _safeRequest(
          () => request(ZhengfangMode.webVpn),
        );
        if (!current()) throw expired;
        if (!isAuthExpiredResponse(response)) return response;
      } on DioException catch (e, stack) {
        epoch.allowFailureTranslation(e, stack);
        if (!CancelToken.isCancel(e) &&
            AuthFailureClassifier.fromTransport(e) !=
                AuthFailureKind.localBackpressure) {
          _clearRouteIfCurrent(routeKey);
        }
        rethrow;
      }
    }
    final session = await captureAcademicSession(identity);
    if (session == null || !current()) throw expired;
    if (CampusQueryOperation.current?.claim(CampusQueryReplay.authentication) ==
        false) {
      throw const AcademicAuthRecoveryPendingException(
        reason: 'authentication_replay_budget_exhausted',
      );
    }
    final result = await epoch.run(
      () => adapter.establishAcademicSession(
        useWebVpn: true,
        automatic: true,
        expectedAcademicSession: session,
        syncWebViewCookies: false,
      ),
    );
    if (!current()) throw expired;
    if (result is! AcademicCasSsoSuccess) {
      final failure = result is AcademicCasSsoFailure ? result : null;
      final kind = failure?.kind;
      switch (kind) {
        case AuthFailureKind.localBackpressure ||
            AuthFailureKind.serverRateLimited ||
            AuthFailureKind.autoRecoveryCircuitOpen:
          // 背压、服务端退避与熔断保留各自节奏，不得改写成网关故障。
          throw AcademicAuthRecoveryPendingException(
            kind: kind,
            rateLimit: failure?.rateLimit,
          );
        case AuthFailureKind.casSessionExpired ||
            AuthFailureKind.academicSessionExpired:
          _clearRouteIfCurrent(routeKey);
          throw expired;
        case AuthFailureKind.staleOperation:
          throw expired;
        case AuthFailureKind.protocolParseError ||
            AuthFailureKind.loginPageMisclassified ||
            AuthFailureKind.sessionNotRetained:
          throw CasProtocolException('CAS 交换返回协议异常');
        default:
          _clearRouteIfCurrent(routeKey);
          throw RouteFailure(RouteFailureReason.webVpnGatewayFailed);
      }
    }
    try {
      final retry = await _safeRequest(() => request(ZhengfangMode.webVpn));
      if (!current()) throw expired;
      if (isAuthExpiredResponse(retry)) {
        _clearRouteIfCurrent(routeKey);
        throw expired;
      }
      return retry;
    } on DioException catch (e, stack) {
      epoch.allowFailureTranslation(e, stack);
      if (!CancelToken.isCancel(e) &&
          AuthFailureClassifier.fromTransport(e) !=
              AuthFailureKind.localBackpressure) {
        _clearRouteIfCurrent(routeKey);
      }
      rethrow;
    }
  }

  /// 只读业务的有界再查询，同时返回可用于私有缓存条件提交的身份版本。
  static Future<AcademicGuardedResponse<T>> guardWithSession<T>({
    required Future<Response<T>> Function() request,
    Object authExpiredException = const AcademicAuthExpiredException(),
    AcademicSession? expectedSession,
  }) => _guard<T>(
    request: (_) => request(),
    authExpiredException: authExpiredException,
    expectedSession: expectedSession,
  );

  static Future<AcademicGuardedResponse<T>> _guard<T>({
    required Future<Response<T>> Function(_RecoveryLease session) request,
    required Object authExpiredException,
    AcademicSession? expectedSession,
  }) async {
    final network = CampusNetworkController.instance.operationEpoch;
    network.check();
    final auth = ZhengfangAuth.instance;
    final revision = auth.sessionRevision;
    final account = auth.currentStudentId;
    final epoch = expectedSession?.epoch ?? await _knownEpoch(account);
    var lease = _RecoveryLease(account, revision, epoch);
    if (expectedSession != null) {
      if (expectedSession.owner != account ||
          expectedSession.revision != revision ||
          await withCurrentAcademicSession(expectedSession, () async => true) !=
              true) {
        throw authExpiredException;
      }
    } else if (!_isSessionCurrent(auth, revision)) {
      throw authExpiredException;
    }

    network.check();
    final first = await network.run(() => _safeRequest(() => request(lease)));
    if (!await _leaseIsCurrent(lease)) throw authExpiredException;
    network.check();
    if (isAuthExpiredResponse(first)) {
      if (CampusQueryOperation.current?.claim(
            CampusQueryReplay.authentication,
          ) ==
          false) {
        throw const AcademicAuthRecoveryPendingException(
          reason: 'authentication_replay_budget_exhausted',
        );
      }
      final key = (
        account,
        revision,
        epoch,
        UnifiedAuthService.instance.sessionRevision,
        _stickyNetworkKey(),
      );
      final pending = _recoveries.putIfAbsent(
        key,
        () => network.run(
          () => _recover(lease, const AcademicAuthExpiredException()),
        ),
      );
      try {
        lease = await pending;
      } on AcademicAuthRecoveryPendingException {
        rethrow;
      } on AcademicAuthExpiredException catch (error) {
        if (error.automaticLoginPaused) {
          throw _expiredExceptionFor(
            authExpiredException,
            AutomaticLoginOutcome.manualRequired,
          );
        }
        throw authExpiredException;
      } finally {
        if (identical(_recoveries[key], pending)) _recoveries.remove(key);
      }

      if (!await _leaseIsCurrent(lease)) throw authExpiredException;
      network.check();
      final retry = await network.run(() => _safeRequest(() => request(lease)));
      if (!await _leaseIsCurrent(lease)) throw authExpiredException;
      network.check();
      if (isAuthExpiredResponse(retry)) {
        await network.run(
          () => auth.revokeExpiredSessionIfCurrent(
            revision: lease.revision,
            account: lease.account,
            expectedEpoch: lease.epoch ?? -1,
          ),
        );
        throw authExpiredException;
      }
      return AcademicGuardedResponse(
        response: retry,
        account: lease.account,
        revision: lease.revision,
        epoch: lease.epoch,
        networkEpoch: network,
      );
    }
    return AcademicGuardedResponse(
      response: first,
      account: account,
      revision: revision,
      epoch: epoch,
      networkEpoch: network,
    );
  }

  static Future<bool> _leaseIsCurrent(_RecoveryLease lease) async {
    final network = CampusNetworkController.instance.operationEpoch;
    network.check();
    final auth = ZhengfangAuth.instance;
    if (auth.sessionRevision != lease.revision ||
        auth.currentStudentId != lease.account) {
      return false;
    }
    final session = lease.session;
    if (session == null) return true;
    final current = await withCurrentAcademicSession(session, () async => true);
    network.check();
    return current == true;
  }

  static Future<int> _knownEpoch(String? account) async {
    try {
      final session = await AuthSessionPersistence.instance.read(
        CredentialSessionDomain.academic,
      );
      return session.active && session.account == account ? session.epoch : -1;
    } catch (_) {
      return -1;
    }
  }

  static Future<_RecoveryLease> _recover(
    _RecoveryLease start,
    Object expired, {
    bool skipInitialValidation = false,
  }) async {
    final network = CampusNetworkController.instance.operationEpoch;
    network.check();
    final auth = ZhengfangAuth.instance;
    // 1. 若已有有效教务 cookie（如并发刚刷新完成），不发登录直接复核放行。
    if (!skipInitialValidation) {
      final validated = await _validateDirectSession();
      if (!await _leaseIsCurrent(start)) throw expired;
      if (validated) return start;
    }

    var casUnavailable = false;
    final unified = UnifiedAuthService.instance;
    final casRevision = unified.sessionRevision;
    final casAccount = unified.verifiedAccount;
    final casEpoch = unified.isLoggedIn
        ? await unified.durableUnifiedEpochOrUnknown()
        : -1;
    var casSessionExpired = false;
    if (unified.isLoggedIn) {
      var sso = await auth.establishSessionViaCas(
        automatic: true,
        syncWebViewCookies: false,
      );
      if (sso is AcademicCasSsoFailure &&
          sso.kind == AuthFailureKind.casSessionExpired) {
        casSessionExpired = true;
        if (!await _leaseIsCurrent(start)) throw expired;
        // CAS 会话确实过期：仅当用户开启 CAS 自动恢复时重建 CAS 后再静默换票。
        final casRecovery = await _attemptSilentDomainLogin(
          AuthRecoveryDomain.cas,
          expectedAccount: unified.currentAccount,
        );
        if (!await _leaseIsCurrent(start)) throw expired;
        if (casRecovery.outcome == AutomaticLoginOutcome.committed) {
          sso = await auth.establishSessionViaCas(
            automatic: true,
            syncWebViewCookies: false,
          );
        } else if (casRecovery.outcome == AutomaticLoginOutcome.busy ||
            casRecovery.outcome == AutomaticLoginOutcome.cooldown ||
            casRecovery.outcome == AutomaticLoginOutcome.failed) {
          throw AcademicAuthRecoveryPendingException(
            reason: 'cas_recovery_${casRecovery.outcome.name}',
          );
        } else if (casRecovery.outcome ==
            AutomaticLoginOutcome.manualRequired) {
          final casSettled = await _settleCasExpired(
            unified,
            revision: casRevision,
            account: casAccount,
            expectedEpoch: casEpoch,
            automaticLoginPaused: true,
          );
          if (!casSettled) {
            await _reportAcademicExpired(
              account: start.account,
              automaticRecoveryPaused: true,
            );
          }
          throw _expiredExceptionFor(expired, casRecovery.outcome);
        }
      }
      network.check();
      if (sso is AcademicCasSsoSuccess) {
        casSessionExpired = false;
        return _leaseFromCasSuccess(sso, start: start, expired: expired);
      }
      if (sso is AcademicCasSsoFailure) {
        if (sso.kind == AuthFailureKind.staleOperation ||
            !await _leaseIsCurrent(start)) {
          throw expired;
        }
        if (sso.kind.isRateLimitOrCircuit ||
            sso.kind == AuthFailureKind.localBackpressure) {
          throw AcademicAuthRecoveryPendingException(
            kind: sso.kind,
            rateLimit: sso.rateLimit,
          );
        }
        casUnavailable =
            sso.kind.isNetworkRelated ||
            sso.kind == AuthFailureKind.serverError;
      }
    }

    // 3. 兼容路径 / 测试覆盖：仅当走传统教务凭据或注入测试桩时尝试教务自动登录。
    final attempt = await _attemptSilentAutomaticLogin(
      start.account,
      expectedSession: start.session,
    );
    network.check();
    if (attempt.outcome == AutomaticLoginOutcome.committed) {
      final receipt = attempt.receipt;
      final committedRevision = auth.sessionRevision;
      final startEpoch = start.epoch;
      if (receipt == null ||
          (startEpoch != null &&
              startEpoch >= 0 &&
              receipt.epoch != startEpoch + 1) ||
          !await _receiptProvesCurrentSession(
            receipt,
            ownerAccount: start.account,
            revisionBeforeCommit: start.revision,
          )) {
        throw expired;
      }
      if (auth.sessionRevision != committedRevision) throw expired;
      if (casSessionExpired) {
        await _settleCasExpired(
          unified,
          revision: casRevision,
          account: casAccount,
          expectedEpoch: casEpoch,
          automaticLoginPaused: false,
        );
      }
      return _RecoveryLease(receipt.account, committedRevision, receipt.epoch);
    }
    if (!_isSessionCurrent(auth, start.revision)) throw expired;
    if ((casUnavailable &&
            attempt.outcome == AutomaticLoginOutcome.notEligible) ||
        attempt.outcome == AutomaticLoginOutcome.busy ||
        attempt.outcome == AutomaticLoginOutcome.cooldown ||
        attempt.outcome == AutomaticLoginOutcome.failed) {
      throw AcademicAuthRecoveryPendingException(
        reason: 'academic_recovery_${attempt.outcome.name}',
      );
    }
    var casSettled = false;
    if (casSessionExpired) {
      casSettled = await _settleCasExpired(
        unified,
        revision: casRevision,
        account: casAccount,
        expectedEpoch: casEpoch,
        automaticLoginPaused:
            attempt.outcome == AutomaticLoginOutcome.manualRequired,
      );
    }
    await auth.revokeExpiredSessionIfCurrent(
      revision: start.revision,
      account: start.account,
      expectedEpoch: start.epoch ?? -1,
    );
    if (!casSettled) {
      unawaited(
        _reportAcademicExpired(
          account: start.account,
          automaticRecoveryPaused:
              attempt.outcome == AutomaticLoginOutcome.manualRequired,
        ),
      );
    }
    throw _expiredExceptionFor(expired, attempt.outcome);
  }

  static Future<void> _reportAcademicExpired({
    required String? account,
    required bool automaticRecoveryPaused,
  }) => AuthExpiryNotifier.instance.report(
    domain: AuthExpiryDomain.academic,
    account: account,
    automaticRecoveryPaused: automaticRecoveryPaused,
    message: automaticRecoveryPaused ? '自动登录已暂停，请手动登录一次' : '教务登录已过期，请重新登录',
  );

  /// 收敛教务侧确认过期的统一认证会话；只有旧会话确实被收敛时才返回 true。
  ///
  /// 会话已被显式登出、换号或新登录取代，或撤销调用暂时失败时返回 false，
  /// 由调用方决定是否改报教务失效，绝不误撤销或误报新会话。
  static Future<bool> _settleCasExpired(
    UnifiedAuthService unified, {
    required int revision,
    required String? account,
    required int expectedEpoch,
    required bool automaticLoginPaused,
  }) async {
    final owner = account?.trim() ?? '';
    if (owner.isEmpty ||
        unified.sessionRevision != revision ||
        (unified.currentAccount?.trim() ?? '') != owner) {
      return false;
    }
    ExpiredSessionRevocation settlement;
    try {
      settlement = await unified.revokeExpiredSessionIfCurrent(
        revision: revision,
        account: account,
        expectedEpoch: expectedEpoch,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务确认 CAS 过期后收敛统一认证状态失败',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
    switch (settlement) {
      case ExpiredSessionRevocation.superseded:
      case ExpiredSessionRevocation.failed:
        return false;
      case ExpiredSessionRevocation.revoked:
      case ExpiredSessionRevocation.clearedInMemoryOnly:
        break;
    }
    if (unified.isLoggedIn) return false;
    unawaited(
      AuthExpiryNotifier.instance.report(
        domain: AuthExpiryDomain.unified,
        account: account,
        automaticRecoveryPaused: automaticLoginPaused,
        message: automaticLoginPaused ? '自动登录已暂停，请手动登录一次' : '统一认证登录已过期，请重新登录',
      ),
    );
    return true;
  }

  static Future<_RecoveryLease> _leaseFromCasSuccess(
    AcademicCasSsoSuccess sso, {
    required _RecoveryLease start,
    required Object expired,
  }) async {
    final auth = ZhengfangAuth.instance;
    final committedRevision = auth.sessionRevision;
    final startEpoch = start.epoch;
    if ((startEpoch != null &&
            startEpoch >= 0 &&
            sso.receipt.epoch != startEpoch + 1) ||
        !await _receiptProvesCurrentSession(
          sso.receipt,
          ownerAccount: start.account,
          revisionBeforeCommit: start.revision,
        )) {
      throw expired;
    }
    if (auth.sessionRevision != committedRevision) throw expired;
    return _RecoveryLease(
      sso.receipt.account,
      committedRevision,
      sso.receipt.epoch,
    );
  }

  static bool _isSessionCurrent(ZhengfangAuth auth, int revision) =>
      auth.sessionRevision == revision;

  static Future<bool> _receiptProvesCurrentSession(
    SessionCommitResult receipt, {
    required String? ownerAccount,
    required int revisionBeforeCommit,
  }) async {
    final auth = ZhengfangAuth.instance;
    final receiptAccount = receipt.account.trim();
    if (receiptAccount.isEmpty) return false;
    final expected = ownerAccount?.trim() ?? '';
    if (expected.isNotEmpty && receiptAccount != expected) return false;
    if ((auth.currentStudentId?.trim() ?? '') != receiptAccount) return false;
    if (auth.sessionRevision == revisionBeforeCommit) return false;
    final capturedRevision = auth.sessionRevision;
    try {
      return await withCurrentAcademicSession((
            owner: receiptAccount,
            revision: capturedRevision,
            epoch: receipt.epoch,
          ), () async => true) ==
          true;
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        'receipt 归属校验失败',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  static Future<AutomaticLoginAttemptResult> _attemptSilentDomainLogin(
    AuthRecoveryDomain domain, {
    String? expectedAccount,
    CancelToken? cancelToken,
    AcademicSession? academicSession,
  }) async {
    try {
      return await AutomaticLoginService.instance.attemptWithReceipt(
        domain,
        expectedAccount: expectedAccount,
        cancelToken: cancelToken,
        academicSession: academicSession,
      );
    } catch (error, stackTrace) {
      CampusNetworkController.instance.operationEpoch.allowFailureTranslation(
        error,
        stackTrace,
      );
      AppLogger.instance.auth(
        LogLevel.warn,
        '静默自动登录执行异常（${domain.wireName}）',
        error: error,
        stackTrace: stackTrace,
      );
      return const AutomaticLoginAttemptResult(
        outcome: AutomaticLoginOutcome.failed,
      );
    }
  }

  static Future<AutomaticLoginAttemptResult> _attemptSilentAutomaticLogin(
    String? expectedAccount, {
    CancelToken? cancelToken,
    AcademicSession? expectedSession,
  }) async {
    const domain = AuthRecoveryDomain.academic;
    try {
      final receiptOverride = debugAutomaticLoginReceiptOverride;
      if (receiptOverride != null) {
        return await receiptOverride(domain, expectedAccount: expectedAccount);
      }
      final enumOverride = debugAutomaticLoginOverride;
      if (enumOverride != null) {
        return AutomaticLoginAttemptResult(
          outcome: await enumOverride(domain, expectedAccount: expectedAccount),
        );
      }
      return await AutomaticLoginService.instance.attemptWithReceipt(
        domain,
        expectedAccount: expectedAccount,
        cancelToken: cancelToken,
        academicSession: expectedSession,
      );
    } catch (error, stackTrace) {
      CampusNetworkController.instance.operationEpoch.allowFailureTranslation(
        error,
        stackTrace,
      );
      AppLogger.instance.auth(
        LogLevel.warn,
        '静默自动登录执行异常',
        error: error,
        stackTrace: stackTrace,
      );
      return const AutomaticLoginAttemptResult(
        outcome: AutomaticLoginOutcome.failed,
      );
    }
  }

  static Object _expiredExceptionFor(
    Object provided,
    AutomaticLoginOutcome outcome,
  ) {
    if (outcome != AutomaticLoginOutcome.manualRequired) return provided;
    if (provided is AcademicAuthExpiredException) {
      return provided.automaticLoginPaused
          ? provided
          : const AcademicAuthExpiredException(automaticLoginPaused: true);
    }
    return const AcademicAuthManualLoginRequiredException();
  }

  static Future<Response<T>> _safeRequest<T>(
    Future<Response<T>> Function() request,
  ) async {
    try {
      return await request();
    } on DioException catch (e) {
      final response = e.response;
      if (response == null ||
          (!isAuthExpiredResponse(response) &&
              !WebVpnCompat.requiresAcademicProxy(
                response.requestOptions.uri,
                response.statusCode,
                response.headers.value('location'),
              ))) {
        rethrow;
      }
      return Response<T>(
        requestOptions: response.requestOptions,
        data: response.data is T ? response.data as T : null,
        headers: response.headers,
        statusCode: response.statusCode,
        statusMessage: response.statusMessage,
        isRedirect: response.isRedirect,
        redirects: response.redirects,
        extra: response.extra,
      );
    }
  }

  static Future<bool> _validateDirectSession() async {
    try {
      final auth = ZhengfangAuth.instance;
      if (!auth.isLoggedIn) return false;
      final revision = auth.sessionRevision;
      final ok =
          await auth.validateSession(
            revokeOnInvalid: false,
            caller: 'academic_guard',
            propagateBackpressure: true,
          ) ==
          true;
      return ok && _isSessionCurrent(auth, revision);
    } catch (e, s) {
      CampusNetworkController.instance.operationEpoch.allowFailureTranslation(
        e,
        s,
      );
      if (AuthFailureClassifier.fromTransport(e) ==
          AuthFailureKind.localBackpressure) {
        rethrow;
      }
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务直连会话校验异常',
        error: e,
        stackTrace: s,
      );
      return false;
    }
  }
}
