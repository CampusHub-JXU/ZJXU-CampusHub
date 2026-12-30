import 'dart:async';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;

import '../logging/app_logger.dart';
import '../network/campus_network_controller.dart';
import '../network/campus_query_operation.dart';
import '../network/dio_client.dart';
import '../network/webvpn_compat.dart';
import '../network/route_failure.dart';
import 'cas_routed_access.dart';
import 'academic_request_identity.dart';
import 'academic_evaluation.dart';
import 'auth_failure.dart';
import 'auth_operation_coordinator.dart';
import 'auth_recovery_state_store.dart';
import 'auth_session_persistence.dart';
import 'cas_auth_broker.dart' show CasService;
import 'credential_store.dart';
import 'isolated_auth_session.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// CAS → 正方教务 SSO 桥接结果。
sealed class AcademicCasSsoResult {
  const AcademicCasSsoResult();
}

/// SSO 成功建立且学号已通过教务业务接口正向验证并原子提交。
class AcademicCasSsoSuccess extends AcademicCasSsoResult {
  const AcademicCasSsoSuccess({
    required this.studentId,
    this.candidateStudentId,
    required this.receipt,
    this.selectedMode = ZhengfangMode.direct,
  });

  final String studentId;
  final String? candidateStudentId;
  final SessionCommitResult receipt;
  final ZhengfangMode selectedMode;
}

/// SSO 失败，包含独立错误分类（严禁归类为密码错误或误清 CAS 会话）。
class AcademicCasSsoFailure extends AcademicCasSsoResult {
  const AcademicCasSsoFailure(
    this.message, {
    required this.kind,
    this.rateLimit,
  });

  final String message;
  final AuthFailureKind kind;
  final AuthRateLimitException? rateLimit;
}

class _CasSsoFlight {
  _CasSsoFlight(this.commitContract);

  final Object commitContract;
  final CancelToken token = CancelToken();
  late Future<AcademicCasSsoResult> future;
  int waiters = 0;
  bool settled = false;
}

class _AcademicProxyRequired implements Exception {}

/// 教务（正方 `jwzx.zjxu.edu.cn`）专用 CAS SSO 适配器。
///
/// 严格执行双 CookieJar 隔离与正向身份验证：
/// 1. 在隔离的 `casSession` 中访问 `newca.zjxu.edu.cn/cas/login?service=...casClient/login/jw...`
///    获取 ST 并完成 `casClient` 桥接跳转，CAS TGC 绝不进入 `academicSession`；
/// 2. 识别跳转中的 `http://jwzx.zjxu.edu.cn/jwglxt/zfssologin?...`，在**发送前**
///    强制升级为 `https://`，绝不以明文 HTTP 发送 `verify`/`userName`；
/// 3. `zfssologin` 的 `userName` 参数仅作为候选学号（`candidateStudentId`），必须通过
///    `index_initMenu.html` / `index_cxYhxxIndex.html` 正向提取已认证学号 `xh`，
///    严禁把 CAS 一卡通号写为教务学号；
/// 4. 通过 `expectedEpoch` 原子提交至 `CredentialSessionDomain.academic` 与
///    `zhengfangCookieJar`，失败绝不撤销 CAS 会话。
class AcademicCasSsoAdapter {
  AcademicCasSsoAdapter._();

  static final AcademicCasSsoAdapter instance = AcademicCasSsoAdapter._();

  static const String newcaHost = 'newca.zjxu.edu.cn';
  static const String jwzxHost = 'jwzx.zjxu.edu.cn';
  static const String defaultInitMenuUrl =
      'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs';
  static const String defaultUserInfoUrl =
      'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_cxYhxxIndex.html?gnmkdm=index&layout=default';
  static const Duration defaultBudget = Duration(seconds: 20);
  static const Duration _hopTimeout = Duration(seconds: 10);
  static const int maxHops = 10;

  /// 单跳超时不得超出外层 [CampusQueryOperation] 的剩余预算，避免嵌套在
  /// 更短总时限内时单跳挂起超过整体操作窗口。
  Duration get _cappedHopTimeout {
    final operation = CampusQueryOperation.current;
    if (operation == null) return _hopTimeout;
    operation.check();
    final remaining = operation.remaining;
    if (remaining <= Duration.zero) {
      throw TimeoutException('校园查询已超过总时限');
    }
    return remaining < _hopTimeout ? remaining : _hopTimeout;
  }

  static Uri get entryUri => Uri.parse(
    'https://$newcaHost/cas/login'
    '?service=${Uri.encodeComponent(CasService.academic.serviceUrl)}',
  );

  /// Test-only override; the controller owns physical network observation.
  @visibleForTesting
  int Function()? networkGenerationProvider;

  int get networkGeneration =>
      networkGenerationProvider?.call() ??
      CampusNetworkController.instance.generation;

  /// 测试注入：替换整条 SSO 执行（保留 single-flight 测试能力）。
  @visibleForTesting
  Future<AcademicCasSsoResult> Function({
    required bool automatic,
    required bool syncWebViewCookies,
    AuthRecoveryTicket? recoveryTicket,
    AcademicSession? expectedAcademicSession,
    CancelToken? cancelToken,
  })?
  debugEstablishOverride;

  final Map<Object, _CasSsoFlight> _flights = {};
  Object? _proxyIdentity;
  Object get _currentProxyIdentity => (
    currentAcademicIdentity,
    UnifiedAuthService.instance.sessionRevision,
    networkGeneration,
  );
  bool get hasVerifiedProxySession => _proxyIdentity == _currentProxyIdentity;

  /// 将可信正方 HTTP URL 升级为 HTTPS；非 `jwzx.zjxu.edu.cn` 原样返回。
  static Uri upgradeAcademicHttpToHttps(Uri uri) {
    if (uri.scheme.toLowerCase() == 'http' &&
        uri.host.toLowerCase() == jwzxHost) {
      return uri.replace(
        scheme: 'https',
        port: uri.port == 80 ? null : uri.port,
      );
    }
    return uri;
  }

  /// 校验跳转目标是否属于受信任的 CAS / 教务 SSO 宿主与路径前缀。
  static bool isTrustedSsoUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if (uri.userInfo.isNotEmpty) return false;
    final pathLower = uri.path.toLowerCase();
    if (host == newcaHost) {
      if (scheme != 'https') return false;
      if (uri.hasPort && uri.port != 443) return false;
      return pathLower == '/cas/login' ||
          pathLower.startsWith('/cas/') ||
          pathLower.startsWith('/casclient/login/jw');
    }
    if (host == jwzxHost) {
      if (scheme != 'https' && scheme != 'http') return false;
      if (uri.hasPort && uri.port != 443 && uri.port != 80) return false;
      return pathLower.startsWith('/jwglxt/');
    }
    return false;
  }

  /// 正向解析 `index_initMenu.html` / `index_cxYhxxIndex.html` 中的真实学号。
  ///
  /// 仅当页面非登录页且存在正方已认证用户标识（`sessionUserKey` 或 `xh`）时返回。
  @visibleForTesting
  static String? extractVerifiedStudentIdFromAcademicPage(String body) {
    if (body.isEmpty) return null;
    if (looksLikeZhengfangLoginHtml(body)) return null;

    // 1. JSON 形态（如 index_cxYhxxIndex.html）
    final jsonMatch = RegExp(
      r'"(?:xh|sessionUserKey|userCode)"\s*:\s*"([A-Za-z0-9_-]{4,32})"',
      caseSensitive: false,
    ).firstMatch(body);
    if (jsonMatch != null) {
      final candidate = jsonMatch.group(1)?.trim() ?? '';
      if (_isPlausibleStudentId(candidate)) return candidate;
    }

    // 2. HTML hidden / input：id/name="sessionUserKey" 或 "xh"
    final inputValueFirst = RegExp(
      r'<input\b[^>]*\bvalue=["\x27]([A-Za-z0-9_-]{4,32})["\x27][^>]*\b(?:id|name)=["\x27](?:sessionUserKey|xh)["\x27]',
      caseSensitive: false,
    ).firstMatch(body);
    if (inputValueFirst != null) {
      final candidate = inputValueFirst.group(1)?.trim() ?? '';
      if (_isPlausibleStudentId(candidate)) return candidate;
    }
    final inputIdFirst = RegExp(
      r'<input\b[^>]*\b(?:id|name)=["\x27](?:sessionUserKey|xh)["\x27][^>]*\bvalue=["\x27]([A-Za-z0-9_-]{4,32})["\x27]',
      caseSensitive: false,
    ).firstMatch(body);
    if (inputIdFirst != null) {
      final candidate = inputIdFirst.group(1)?.trim() ?? '';
      if (_isPlausibleStudentId(candidate)) return candidate;
    }

    // 3. JS 变量或页面元素：<p id="col_xh">...</p> / sessionUserKey = '...'
    final jsMatch = RegExp(
      r'(?:\bsessionUserKey|\byhm)\s*[:=]\s*["\x27]([A-Za-z0-9_-]{4,32})["\x27]',
      caseSensitive: false,
    ).firstMatch(body);
    if (jsMatch != null) {
      final candidate = jsMatch.group(1)?.trim() ?? '';
      if (_isPlausibleStudentId(candidate)) return candidate;
    }

    final colXhMatch = RegExp(
      r'''id=["']col_xh["'][^>]*>\s*([A-Za-z0-9_-]{4,32})\s*<''',
      caseSensitive: false,
    ).firstMatch(body);
    if (colXhMatch != null) {
      final candidate = colXhMatch.group(1)?.trim() ?? '';
      if (_isPlausibleStudentId(candidate)) return candidate;
    }

    return null;
  }

  static bool _isPlausibleStudentId(String value) {
    if (value.isEmpty) return false;
    final lower = value.toLowerCase();
    return lower != 'null' && lower != 'undefined' && lower != 'none';
  }

  /// 通过已认证 CAS 会话建立/刷新教务会话（同一身份 + 代次内自动 single-flight）。
  Future<AcademicCasSsoResult> establishAcademicSession({
    bool useWebVpn = false,
    bool automatic = false,
    bool syncWebViewCookies = true,
    AuthRecoveryTicket? recoveryTicket,
    AcademicSession? expectedAcademicSession,
    CancelToken? cancelToken,
  }) async {
    CampusQueryOperation.current?.check();
    cancelToken ??= CampusQueryOperation.current?.token;
    final override = debugEstablishOverride;
    if (override != null) {
      return override(
        automatic: automatic,
        syncWebViewCookies: syncWebViewCookies,
        recoveryTicket: recoveryTicket,
        expectedAcademicSession: expectedAcademicSession,
        cancelToken: cancelToken,
      );
    }

    final unified = UnifiedAuthService.instance;
    final zhengfang = ZhengfangAuth.instance;
    final casAccount = unified.verifiedAccount;
    if (casAccount == null) {
      return const AcademicCasSsoFailure(
        '请先登录校园一卡通统一认证',
        kind: AuthFailureKind.casSessionExpired,
      );
    }
    const stale = AcademicCasSsoFailure(
      '认证状态已变化，请重试',
      kind: AuthFailureKind.staleOperation,
    );
    final casRevision = unified.sessionRevision;
    final academicRevision = zhengfang.sessionRevision;
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    final networkGenerationAtEntry = networkGeneration;
    bool isCasCurrent() =>
        unified.verifiedAccount == casAccount &&
        unified.sessionRevision == casRevision &&
        epoch.isCurrent &&
        networkGenerationAtEntry == networkGeneration;
    if (cancelToken?.isCancelled ?? false) return stale;

    final origin = automatic
        ? AuthRequestOrigin.automatic
        : AuthRequestOrigin.manual;
    final persistence = AuthSessionPersistence.instance;
    final (int, int) epochs;
    try {
      final values = await Future.wait([
        persistence.readEpoch(CredentialSessionDomain.unified),
        persistence.readEpoch(CredentialSessionDomain.academic),
      ]);
      epochs = (values[0], values[1]);
      await AuthRateLimiter.instance.check(
        AuthRecoveryDomain.academic,
        account: zhengfang.currentStudentId,
        origin: origin,
      );
    } on AuthRateLimitException catch (error) {
      return AcademicCasSsoFailure(
        error.message,
        kind: error.failureKind,
        rateLimit: error,
      );
    } catch (error, stack) {
      epoch.allowFailureTranslation(error, stack);
      return const AcademicCasSsoFailure(
        '暂时无法读取认证状态，请重试',
        kind: AuthFailureKind.protocolParseError,
      );
    }
    epoch.check();
    if (!isCasCurrent() ||
        zhengfang.sessionRevision != academicRevision ||
        (cancelToken?.isCancelled ?? false)) {
      return stale;
    }
    final (casEpoch, academicEpoch) = epochs;
    if (expectedAcademicSession != null &&
        (expectedAcademicSession.epoch != academicEpoch ||
            !isAcademicIdentityCurrent(expectedAcademicSession))) {
      return stale;
    }

    final key = (
      casAccount,
      CasService.academic,
      useWebVpn,
      casRevision,
      casEpoch,
      academicRevision,
      academicEpoch,
      networkGeneration,
    );
    final commitContract = (recoveryTicket?.id, expectedAcademicSession?.epoch);

    final flight = _flights.putIfAbsent(key, () {
      final created = _CasSsoFlight(commitContract);
      final detach = epoch.cancelOnRetirement(created.token);
      final ownDeadline = DateTime.now().add(defaultBudget);
      final deadline =
          CampusQueryOperation.current?.limitDeadline(ownDeadline) ??
          ownDeadline;
      final seenTickets = <String>{};
      final sentAcademicCallbacks = <String>{};
      Future<AcademicCasSsoResult> exchange(bool proxy) => _execute(
        useWebVpn: proxy,
        budgetEnds: deadline,
        seenTickets: seenTickets,
        sentAcademicCallbacks: sentAcademicCallbacks,
        casAccount: casAccount,
        casEpoch: casEpoch,
        expectedEpoch: academicEpoch,
        isIdentityCurrent: () =>
            isCasCurrent() && zhengfang.sessionRevision == academicRevision,
        networkGeneration: networkGeneration,
        automatic: automatic,
        origin: origin,
        recoveryTicket: recoveryTicket,
        expectedAcademicSession: expectedAcademicSession,
        cancelToken: created.token,
      );
      created.future = epoch
          .run(() async {
            try {
              return await exchange(useWebVpn);
            } on _AcademicProxyRequired {
              epoch.check();
              return exchange(true);
            }
          })
          .whenComplete(() {
            detach();
            created.settled = true;
            if (identical(_flights[key], created)) _flights.remove(key);
          });
      return created;
    });
    // A recovery receipt is tied to its own ticket and expected session.
    if (flight.commitContract != commitContract) return stale;

    flight.waiters++;
    final waiter = Completer<AcademicCasSsoResult>();
    var released = false;
    void releaseWaiter() {
      if (released) return;
      released = true;
      flight.waiters--;
      if (flight.waiters <= 0 && !flight.settled) {
        if (identical(_flights[key], flight)) _flights.remove(key);
        if (!flight.token.isCancelled) {
          flight.token.cancel('all cas sso callers cancelled');
        }
      }
    }

    unawaited(
      flight.future.then(
        (result) {
          if (!waiter.isCompleted) {
            waiter.complete(result);
            releaseWaiter();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!waiter.isCompleted) {
            waiter.completeError(error, stackTrace);
            releaseWaiter();
          }
        },
      ),
    );
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        if (!waiter.isCompleted) {
          waiter.complete(
            const AcademicCasSsoFailure(
              '教务认证已取消',
              kind: AuthFailureKind.staleOperation,
            ),
          );
          releaseWaiter();
        }
      } else {
        unawaited(
          cancelToken.whenCancel.then((_) {
            if (!waiter.isCompleted) {
              waiter.complete(
                const AcademicCasSsoFailure(
                  '教务认证已取消',
                  kind: AuthFailureKind.staleOperation,
                ),
              );
              releaseWaiter();
            }
          }),
        );
      }
    }
    final result = await waiter.future;
    epoch.check();
    if (result is AcademicCasSsoSuccess && !isCasCurrent()) return stale;
    if (result is AcademicCasSsoSuccess && syncWebViewCookies && !automatic) {
      unawaited(zhengfang.syncCookiesToWebViewForMode(result.selectedMode));
    }
    return result;
  }

  Future<AcademicCasSsoResult> _execute({
    required bool useWebVpn,
    required DateTime budgetEnds,
    required Set<String> seenTickets,
    required Set<String> sentAcademicCallbacks,
    required String casAccount,
    required int casEpoch,
    required int expectedEpoch,
    required bool Function() isIdentityCurrent,
    required int networkGeneration,
    required bool automatic,
    required AuthRequestOrigin origin,
    required CancelToken cancelToken,
    AuthRecoveryTicket? recoveryTicket,
    AcademicSession? expectedAcademicSession,
  }) async {
    final zhengfang = ZhengfangAuth.instance;
    final budgetTimer = Timer(budgetEnds.difference(DateTime.now()), () {
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('academic cas sso budget exceeded');
      }
    });

    final epoch = CampusNetworkController.instance.operationEpoch;
    CampusQueryOperation.current?.record(
      'authenticate',
      domain: 'academic',
      generation: epoch.id,
    );
    bool isStale() {
      epoch.check();
      return cancelToken.isCancelled || !isIdentityCurrent();
    }

    Future<bool> isCasEpochStale() async {
      final current = await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      );
      return isStale() || current != casEpoch;
    }

    try {
      await DioClient.instance.ensureInitialized();
      if (isStale()) {
        return const AcademicCasSsoFailure(
          '认证状态已变化，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }

      if (await isCasEpochStale() ||
          (expectedAcademicSession != null &&
              (expectedAcademicSession.epoch != expectedEpoch ||
                  !isAcademicIdentityCurrent(expectedAcademicSession)))) {
        return const AcademicCasSsoFailure(
          '教务会话版本已变化，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }

      if (useWebVpn) {
        CampusQueryOperation.current?.check();
        await CasRoutedAccess.ensureGateway(cancelToken, budgetEnds);
      }
      // 网关换票可能刷新 CAS Cookie。此后按请求 origin 分别快照两个事务。
      final casSession = await IsolatedAuthSession.create(
        sourceJar: DioClient.instance.unifiedAuthCookieJar,
        seedUris: [
          Uri.parse('https://$newcaHost/cas/login'),
          Uri.parse('https://$newcaHost/casClient/login/jw'),
          Uri.parse('https://$newcaHost/'),
        ],
        template: DioClient.instance.unifiedAuthDio,
      );
      final mode = useWebVpn ? ZhengfangMode.webVpn : ZhengfangMode.direct;
      final route = CasRoute(mode);
      final targetJar = useWebVpn
          ? DioClient.instance.unifiedAuthCookieJar
          : DioClient.instance.zhengfangCookieJar;
      final academicSession = await IsolatedAuthSession.create(
        sourceJar: useWebVpn ? targetJar : CookieJar(),
        seedUris: [Uri.parse(route.url(defaultInitMenuUrl))],
        template: zhengfang.academicDioForMode(mode),
      );

      var currentUri = entryUri;
      String? candidateStudentId;
      Response<String>? jwzxLandingResponse;

      for (var hop = 0; hop < maxHops; hop++) {
        CampusQueryOperation.current?.check();
        if (await isCasEpochStale() || DateTime.now().isAfter(budgetEnds)) {
          return AcademicCasSsoFailure(
            DateTime.now().isAfter(budgetEnds) ? '教务单点登录超时，请重试' : '认证状态已变化，请重试',
            kind: DateTime.now().isAfter(budgetEnds)
                ? AuthFailureKind.timeout
                : AuthFailureKind.staleOperation,
          );
        }

        currentUri = upgradeAcademicHttpToHttps(currentUri);
        if (!isTrustedSsoUri(currentUri)) {
          AppLogger.instance.auth(
            LogLevel.warn,
            'CAS->教务 SSO 拒绝非受信目标: ${currentUri.host}${currentUri.path}',
          );
          return const AcademicCasSsoFailure(
            '检测到非受信任的认证跳转地址',
            kind: AuthFailureKind.protocolParseError,
          );
        }

        final host = currentUri.host.toLowerCase();
        final academicCallback =
            host == jwzxHost &&
            currentUri.path.toLowerCase().contains('zfssologin');
        if (academicCallback) {
          final callback =
              currentUri.queryParameters['verify'] ?? currentUri.toString();
          if (!sentAcademicCallbacks.add(callback)) {
            return const AcademicCasSsoFailure(
              '检测到重复的教务认证回调，已中止登录',
              kind: AuthFailureKind.protocolParseError,
            );
          }
          final paramUser = currentUri.queryParameters['userName']?.trim();
          if (paramUser != null && paramUser.isNotEmpty) {
            candidateStudentId = paramUser;
          }
        }

        final targetSession = host == newcaHost ? casSession : academicSession;
        final hopDomain = host == newcaHost
            ? AuthRecoveryDomain.cas
            : AuthRecoveryDomain.academic;

        CampusQueryOperation.current?.check();
        final Response<String> response;
        try {
          // An ambiguous transport error cannot make a one-time callback safe to replay.
          final oneTime =
              academicCallback || urlHasCasTicket(currentUri.toString());
          Future<Response<String>>? callbackRequest;
          Future<Response<String>> getHop(Dio dio, CancelToken token) =>
              dio.getUri<String>(
                host == jwzxHost
                    ? Uri.parse(route.url(currentUri.toString()))
                    : currentUri,
                cancelToken: token,
                options: Options(
                  responseType: ResponseType.plain,
                  followRedirects: false,
                  validateStatus: (s) => s != null && s < 1000,
                ),
              );
          response = await targetSession.send<String>(
            label: 'CAS-教务SSO(${host == newcaHost ? 'CAS' : '教务'})',
            cancelToken: cancelToken,
            requestTimeout: _cappedHopTimeout,
            request: (dio, token) => oneTime
                ? (callbackRequest ??= getHop(dio, token))
                : getHop(dio, token),
          );
        } on DioException catch (error, stack) {
          epoch.allowFailureTranslation(error, stack);
          if (CancelToken.isCancel(error) || isStale()) {
            return const AcademicCasSsoFailure(
              '教务认证已取消',
              kind: AuthFailureKind.staleOperation,
            );
          }
          final status = error.response?.statusCode;
          if (AuthFailureClassifier.fromHttpResponse(
                status,
                retryAfter: error.response?.headers.value('retry-after'),
              ) ==
              AuthFailureKind.serverRateLimited) {
            final retryAfter = AuthRateLimiter.extractRetryAfter(
              error.response!.headers,
            );
            final remaining = await AuthRateLimiter.instance.recordFailure(
              hopDomain,
              account: hopDomain == AuthRecoveryDomain.cas
                  ? casAccount
                  : zhengfang.currentStudentId,
              reason: 'cas_sso_http_$status',
              retryAfter: retryAfter,
              origin: origin,
              serverRateLimited: true,
              networkGeneration: networkGeneration,
            );
            return AcademicCasSsoFailure(
              '认证服务繁忙，请稍后重试（HTTP $status）',
              kind: AuthFailureKind.serverRateLimited,
              rateLimit: AuthRateLimiter.instance.buildException(
                hopDomain,
                account: hopDomain == AuthRecoveryDomain.cas
                    ? casAccount
                    : zhengfang.currentStudentId,
                reason: 'cas_sso_http_$status',
                fallbackRemaining: remaining,
                serverRateLimited: true,
                retryAfter: retryAfter,
              ),
            );
          }
          final kind = AuthFailureClassifier.fromTransport(error);
          if (automatic) {
            await AuthRateLimiter.instance.recordFailure(
              AuthRecoveryDomain.academic,
              account: zhengfang.currentStudentId,
              reason: 'cas_sso_transport_${kind.name}',
              origin: origin,
              failureKind: kind,
              networkGeneration: networkGeneration,
            );
          }
          return AcademicCasSsoFailure(_transportMessageFor(kind), kind: kind);
        }

        if (await isCasEpochStale()) {
          return const AcademicCasSsoFailure(
            '认证状态已变化，请重试',
            kind: AuthFailureKind.staleOperation,
          );
        }

        final status = response.statusCode ?? 0;
        if (AuthFailureClassifier.fromHttpResponse(
              status,
              retryAfter: response.headers.value('retry-after'),
            ) ==
            AuthFailureKind.serverRateLimited) {
          final retryAfter = AuthRateLimiter.extractRetryAfter(
            response.headers,
          );
          final remaining = await AuthRateLimiter.instance.recordFailure(
            hopDomain,
            account: hopDomain == AuthRecoveryDomain.cas
                ? casAccount
                : zhengfang.currentStudentId,
            reason: 'cas_sso_http_$status',
            retryAfter: retryAfter,
            origin: origin,
            serverRateLimited: true,
            networkGeneration: networkGeneration,
          );
          return AcademicCasSsoFailure(
            '认证服务繁忙，请稍后重试（HTTP $status）',
            kind: AuthFailureKind.serverRateLimited,
            rateLimit: AuthRateLimiter.instance.buildException(
              hopDomain,
              account: hopDomain == AuthRecoveryDomain.cas
                  ? casAccount
                  : zhengfang.currentStudentId,
              reason: 'cas_sso_http_$status',
              fallbackRemaining: remaining,
              serverRateLimited: true,
              retryAfter: retryAfter,
            ),
          );
        }

        if (status >= 500 && status < 600) {
          if (automatic) {
            await AuthRateLimiter.instance.recordFailure(
              AuthRecoveryDomain.academic,
              account: zhengfang.currentStudentId,
              reason: 'cas_sso_http_$status',
              origin: origin,
              failureKind: AuthFailureKind.serverError,
              networkGeneration: networkGeneration,
            );
          }
          return AcademicCasSsoFailure(
            '学校认证服务暂时异常（HTTP $status）',
            kind: AuthFailureKind.serverError,
          );
        }

        if (status == 301 ||
            status == 302 ||
            status == 303 ||
            status == 307 ||
            status == 308) {
          final rawLocation = response.headers.value('location')?.trim() ?? '';
          if (rawLocation.isEmpty) {
            return const AcademicCasSsoFailure(
              '认证跳转缺少目标地址',
              kind: AuthFailureKind.protocolParseError,
            );
          }
          if (!useWebVpn &&
              WebVpnCompat.requiresAcademicProxy(
                currentUri,
                status,
                rawLocation,
              )) {
            throw _AcademicProxyRequired();
          }
          var resolved = currentUri.resolve(rawLocation);
          final wireTarget = response.requestOptions.uri.resolve(rawLocation);
          if (useWebVpn &&
              host == jwzxHost &&
              WebVpnCompat.isAcademicProxy(wireTarget)) {
            resolved = wireTarget.replace(
              host: jwzxHost,
              path: wireTarget.path.substring(
                wireTarget.path.toLowerCase().indexOf('/jwglxt/'),
              ),
            );
          }
          final nextUri = upgradeAcademicHttpToHttps(resolved);
          if (!isTrustedSsoUri(nextUri)) {
            AppLogger.instance.auth(
              LogLevel.warn,
              'CAS->教务 SSO 命中非受信重定向: ${nextUri.host}${nextUri.path}',
            );
            return const AcademicCasSsoFailure(
              '检测到非受信任的重定向地址',
              kind: AuthFailureKind.protocolParseError,
            );
          }

          final nextHost = nextUri.host.toLowerCase();
          final nextPath = nextUri.path.toLowerCase();
          final ticket = nextUri.queryParameters['ticket']?.trim() ?? '';
          if (ticket.startsWith('ST-') && !seenTickets.add(ticket)) {
            return const AcademicCasSsoFailure(
              '检测到重复的认证票据，已中止登录',
              kind: AuthFailureKind.protocolParseError,
            );
          }

          // 登录跳转本身不证明 CAS 拒绝了已发送的 TGC。
          if (nextHost == newcaHost &&
              nextPath.startsWith('/cas/login') &&
              !urlHasCasTicket(nextUri.toString())) {
            return const AcademicCasSsoFailure(
              '统一认证未完成教务换票，请重试',
              kind: AuthFailureKind.sessionNotRetained,
            );
          }
          if (nextHost == jwzxHost &&
              isZhengfangLoginEntryUrl(nextUri.toString())) {
            return const AcademicCasSsoFailure(
              '教务单点登录未成功建立会话，请重试',
              kind: AuthFailureKind.sessionNotRetained,
            );
          }

          currentUri = nextUri;
          continue;
        }

        if (status == 200) {
          final html = response.data ?? '';
          if (host == newcaHost) {
            if (confirmsCasSessionRejection(
              response,
              html,
              localSessionExpected: UnifiedAuthService.instance.isLoggedIn,
            )) {
              return const AcademicCasSsoFailure(
                '统一认证会话已过期，请重新登录',
                kind: AuthFailureKind.casSessionExpired,
              );
            }
            return const AcademicCasSsoFailure(
              '统一认证未返回教务单点登录跳转',
              kind: AuthFailureKind.protocolParseError,
            );
          }

          if (looksLikeZhengfangLoginHtml(html)) {
            return const AcademicCasSsoFailure(
              '教务系统返回登录页，单点登录未生效',
              kind: AuthFailureKind.sessionNotRetained,
            );
          }
          jwzxLandingResponse = response;
          break;
        }

        if (status == 401 || status == 901) {
          return const AcademicCasSsoFailure(
            '教务单点登录未获授权（会话无效）',
            kind: AuthFailureKind.sessionNotRetained,
          );
        }
        return AcademicCasSsoFailure(
          '教务单点登录返回异常状态码（HTTP $status）',
          kind: AuthFailureKind.protocolParseError,
        );
      }

      if (jwzxLandingResponse == null) {
        return const AcademicCasSsoFailure(
          '教务单点登录跳转次数超出限制',
          kind: AuthFailureKind.protocolParseError,
        );
      }

      // 正向验证真实学号 `xh`，绝不使用 CAS 一卡通号代替。
      final verifiedStudentId = await _verifyAcademicIdentity(
        route: route,
        academicSession: academicSession,
        landingUri: currentUri,
        landingHtml: jwzxLandingResponse.data ?? '',
        cancelToken: cancelToken,
        isStale: isCasEpochStale,
      );
      if (await isCasEpochStale()) {
        return const AcademicCasSsoFailure(
          '认证状态已变化，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }
      if (verifiedStudentId == null) {
        return const AcademicCasSsoFailure(
          '无法正向验证教务学号身份，请稍后重试',
          kind: AuthFailureKind.protocolParseError,
        );
      }
      if (candidateStudentId != null &&
          candidateStudentId.isNotEmpty &&
          candidateStudentId != verifiedStudentId) {
        AppLogger.instance.auth(LogLevel.warn, '教务单点登录回调学号与正向验证结果不一致，拒绝提交');
        return const AcademicCasSsoFailure(
          '教务身份校验不一致，已中止登录',
          kind: AuthFailureKind.protocolParseError,
        );
      }
      if (recoveryTicket != null &&
          recoveryTicket.account != verifiedStudentId) {
        return const AcademicCasSsoFailure(
          '自动恢复账号与验证结果不一致',
          kind: AuthFailureKind.staleOperation,
        );
      }

      final SessionCommitResult? commitResult;
      final preserveSession =
          useWebVpn &&
          expectedAcademicSession != null &&
          recoveryTicket == null;
      if (preserveSession) {
        if (verifiedStudentId != expectedAcademicSession.owner) {
          return const AcademicCasSsoFailure(
            '教务身份校验不一致',
            kind: AuthFailureKind.staleOperation,
          );
        }
        if (isStale()) {
          return const AcademicCasSsoFailure(
            '认证状态已变化，请重试',
            kind: AuthFailureKind.staleOperation,
          );
        }
        commitResult = await AuthSessionPersistence.instance
            .commitWithIsolatedSession(
              CredentialSessionDomain.academic,
              account: verifiedStudentId,
              expectedEpoch: expectedEpoch,
              session: academicSession,
              target: targetJar,
              expectedUnifiedEpoch: casEpoch,
              preserveRevision: true,
              cancelToken: cancelToken,
            );
      } else if (recoveryTicket != null) {
        commitResult = await AuthOperationCoordinator.instance
            .commitIsolatedSessionForTicket(
              recoveryTicket,
              expectedSessionEpoch: expectedEpoch,
              sessionDomain: CredentialSessionDomain.academic,
              session: academicSession,
              target: targetJar,
              expectedUnifiedEpoch: casEpoch,
            );
      } else {
        commitResult = await AuthSessionPersistence.instance
            .commitWithIsolatedSession(
              CredentialSessionDomain.academic,
              account: verifiedStudentId,
              expectedEpoch: expectedEpoch,
              session: academicSession,
              target: targetJar,
              expectedUnifiedEpoch: casEpoch,
              cancelToken: cancelToken,
            );
      }
      if (commitResult == null) {
        return const AcademicCasSsoFailure(
          '教务会话已被其它操作更新，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }
      if (await isCasEpochStale()) {
        if (!preserveSession) {
          await AuthSessionPersistence.instance.revokeIfCurrent(
            CredentialSessionDomain.academic,
            account: commitResult.account,
            epoch: commitResult.epoch,
          );
        }
        return const AcademicCasSsoFailure(
          '认证状态已变化，请重试',
          kind: AuthFailureKind.staleOperation,
        );
      }

      if (!preserveSession) {
        zhengfang.applyCasSsoCommit(studentId: verifiedStudentId);
      }
      if (useWebVpn) _proxyIdentity = _currentProxyIdentity;
      await AuthRateLimiter.instance.reset(
        AuthRecoveryDomain.academic,
        account: verifiedStudentId,
      );
      AppLogger.instance.auth(LogLevel.info, '教务 CAS 单点登录成功，已正向验证学号');
      return AcademicCasSsoSuccess(
        selectedMode: mode,
        studentId: verifiedStudentId,
        candidateStudentId: candidateStudentId,
        receipt: commitResult,
      );
    } on _AcademicProxyRequired {
      rethrow;
    } on RouteFailure catch (error, stack) {
      epoch.allowFailureTranslation(error, stack);
      return AcademicCasSsoFailure(
        error.toString(),
        kind: AuthFailureKind.vpnRouteFailed,
      );
    } on DioException catch (error, stack) {
      epoch.allowFailureTranslation(error, stack);
      if (CancelToken.isCancel(error) || isStale()) {
        return const AcademicCasSsoFailure(
          '教务认证已取消',
          kind: AuthFailureKind.staleOperation,
        );
      }
      final kind = AuthFailureClassifier.fromTransport(error);
      return AcademicCasSsoFailure(_transportMessageFor(kind), kind: kind);
    } catch (error, stack) {
      epoch.allowFailureTranslation(error, stack);
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务 CAS 单点登录异常: ${error.runtimeType}',
      );
      return AcademicCasSsoFailure(
        '教务单点登录失败，请重试',
        kind: AuthFailureClassifier.fromTransport(error),
      );
    } finally {
      budgetTimer.cancel();
    }
  }

  /// 生产诊断用：只记录页面结构标记和字段名，绝不记录 Cookie、学号或页面正文。
  ///
  /// 用于定位教务改版后 `xh/sessionUserKey` 提取失败：在认证轨迹里留下
  /// 200 页面是否登录页、是否带已认证标记、输入框 id/name 以及可疑变量名。
  static String _describeAcademicPageForDiagnostics(String body) {
    final markerNames = <String>[];
    void mark(String name, bool present) {
      if (present) markerNames.add(name);
    }

    final lower = body.toLowerCase();
    mark('login', looksLikeZhengfangLoginHtml(body));
    mark('auth', looksLikeAuthenticatedAcademicHtml(body));
    mark('suk', lower.contains('sessionuserkey'));
    mark('xh', lower.contains('xh'));
    mark('col_xh', lower.contains('col_xh'));
    mark('usercode', lower.contains('usercode'));
    mark('yhm', lower.contains('yhm'));
    mark('login_slogin', lower.contains('login_slogin'));
    mark('initmenu', lower.contains('index_initmenu'));
    mark('cxyhxx', lower.contains('index_cxyhxxindex'));
    mark(
      'meta_refresh',
      lower.contains('http-equiv="refresh"') ||
          lower.contains("http-equiv='refresh'"),
    );
    mark(
      'js_redirect',
      lower.contains('location.href') ||
          lower.contains('location.replace') ||
          lower.contains('window.location') ||
          lower.contains('top.location'),
    );

    final titleMatch = RegExp(
      r'<title[^>]*>([^<]{0,80})</title>',
      caseSensitive: false,
    ).firstMatch(body);
    final title = (titleMatch?.group(1) ?? '')
        .replaceAll(RegExp(r'\d'), '#')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final fieldNames = <String>{};
    try {
      final document = html_parser.parse(body);
      for (final element in document.querySelectorAll(
        'input,select,textarea,form',
      )) {
        for (final key in const ['id', 'name']) {
          final value = element.attributes[key]?.trim().toLowerCase() ?? '';
          if (value.isNotEmpty &&
              value.length <= 32 &&
              RegExp(r'^[a-z0-9_-]+$').hasMatch(value)) {
            fieldNames.add(value);
          }
        }
        if (fieldNames.length >= 32) break;
      }
    } catch (_) {
      // 诊断失败不能影响登录主流程。
    }

    final interestingNames = <String>{};
    final identifierPattern = RegExp(r'\b[A-Za-z_$][A-Za-z0-9_$]{1,40}\b');
    for (final match in identifierPattern.allMatches(body)) {
      final word = match.group(0)!;
      final wordLower = word.toLowerCase();
      final interesting =
          wordLower == 'xh' ||
          wordLower.startsWith('xh') ||
          wordLower.contains('userkey') ||
          wordLower.contains('usercode') ||
          wordLower.contains('studentid') ||
          wordLower.contains('studentno') ||
          wordLower.contains('sessionuser');
      if (interesting) {
        interestingNames.add(word);
        if (interestingNames.length >= 16) break;
      }
    }

    return 'len=${body.length} title="${title.isNotEmpty ? title : '-'}" '
        'markers=[${markerNames.join(',')}] '
        'fields=[${fieldNames.join(',')}] '
        'ids=[${interestingNames.join(',')}]';
  }

  static String _pathOnlyForDiagnostics(String? url) {
    if (url == null || url.trim().isEmpty) return '-';
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return '-';
    return uri.path.isEmpty ? '/' : uri.path;
  }

  /// 已认证教务落地页路径白名单。
  ///
  /// 学校开启强制评教时，`index_initMenu.html` 会 302 到学生评教页
  /// `/jwglxt/xspjgl/xspj_cxXspjIndex.html`；该页同样带有真实
  /// `sessionUserKey`，必须视为合法已认证落地页，否则会在二次探针上失败。
  static bool _isAuthenticatedAcademicLandingPath(String path) {
    return AcademicEvaluation.isAuthenticatedLandingPath(path);
  }

  static void _noteEvaluationLanding(Uri landingUri, String landingHtml) {
    if (AcademicEvaluation.isEvaluationPath(landingUri.path) ||
        AcademicEvaluation.looksLikeEvaluationHtml(landingHtml)) {
      ZhengfangAuth.instance.markStudentEvaluationRequired(
        url: AcademicEvaluation.defaultUrl,
      );
    } else {
      ZhengfangAuth.instance.clearStudentEvaluationRequired();
    }
  }

  Future<String?> _verifyAcademicIdentity({
    required CasRoute route,
    required IsolatedAuthSession academicSession,
    required Uri landingUri,
    required String landingHtml,
    required CancelToken cancelToken,
    required Future<bool> Function() isStale,
  }) async {
    final fromLanding = extractVerifiedStudentIdFromAcademicPage(landingHtml);
    if (fromLanding != null &&
        (_isAuthenticatedAcademicLandingPath(landingUri.path) ||
            looksLikeAuthenticatedAcademicHtml(landingHtml))) {
      _noteEvaluationLanding(landingUri, landingHtml);
      return fromLanding;
    }

    AppLogger.instance.auth(
      LogLevel.info,
      '教务正向验证落地页 path=${_pathOnlyForDiagnostics(landingUri.toString())} '
      'extracted=${fromLanding != null} '
      '${_describeAcademicPageForDiagnostics(landingHtml)}',
    );

    for (final verifyUrl in const [defaultInitMenuUrl, defaultUserInfoUrl]) {
      if (await isStale()) return null;
      CampusQueryOperation.current?.check();
      final resp = await academicSession.send<String>(
        label: '教务学号正向验证',
        cancelToken: cancelToken,
        requestTimeout: _cappedHopTimeout,
        request: (dio, token) => dio.get<String>(
          route.url(verifyUrl),
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (s) => s != null && s < 1000,
          ),
        ),
      );
      final status = resp.statusCode ?? 0;
      if (!route.isWebVpn &&
          WebVpnCompat.requiresAcademicProxy(
            Uri.parse(verifyUrl),
            status,
            resp.headers.value('location'),
          )) {
        throw _AcademicProxyRequired();
      }
      if (status != 200) {
        AppLogger.instance.auth(
          LogLevel.info,
          '教务学号验证响应 path=${Uri.parse(verifyUrl).path} status=$status '
          'location=${_pathOnlyForDiagnostics(resp.headers.value('location'))}',
        );
        continue;
      }
      final body = resp.data ?? '';
      final extracted = extractVerifiedStudentIdFromAcademicPage(body);
      if (extracted != null) {
        _noteEvaluationLanding(Uri.parse(verifyUrl), body);
        return extracted;
      }
      AppLogger.instance.auth(
        LogLevel.info,
        '教务学号验证未提取 path=${Uri.parse(verifyUrl).path} '
        '${_describeAcademicPageForDiagnostics(body)}',
      );
    }
    return null;
  }

  static String _transportMessageFor(AuthFailureKind kind) => switch (kind) {
    AuthFailureKind.localBackpressure => '校园直连请求较多，请稍后重试',
    AuthFailureKind.dnsOrConnectionFailed => '教务或认证域名解析/连接失败，请检查网络或直连规则',
    AuthFailureKind.networkUnavailable => '无法连接学校认证或教务服务器，请检查网络连接',
    AuthFailureKind.vpnRouteFailed => '当前 VPN 策略限制或代理阻断了校园直连通道',
    AuthFailureKind.timeout => '教务单点登录请求超时，请稍后重试',
    _ => '教务单点登录网络异常，请稍后重试',
  };

  @visibleForTesting
  void debugReset() {
    _proxyIdentity = null;
    for (final flight in _flights.values) {
      if (!flight.token.isCancelled) flight.token.cancel('debugReset');
    }
    _flights.clear();
    debugEstablishOverride = null;
    networkGenerationProvider = null;
  }
}
