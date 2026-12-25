import 'dart:async';
import 'dart:io' as io;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:html/parser.dart' as html_parser;

import '../crypto/auth_crypto.dart';
import '../logging/app_logger.dart';
import '../network/cancel_token_x.dart';
import '../network/dio_client.dart';
import '../network/network_epoch.dart';
import '../network/proxy_fallback.dart';
import 'auth_failure.dart';
import 'auth_operation_coordinator.dart';
import 'auth_rate_limiter.dart';
import 'auth_recovery_state_store.dart';
import 'auth_session_persistence.dart';
import 'captcha_challenge.dart';
import 'credential_store.dart';
import 'isolated_auth_session.dart';
import 'login_page_detection.dart';
import 'webview_cookie_bridge.dart';
import 'webview_cookie_sync.dart';

// 登录页 URL / HTML 判定的唯一实现在 login_page_detection.dart；这里 re-export
// 以保持既有 `import 'unified_auth.dart'` 调用点不变。
export 'login_page_detection.dart'
    show isUnifiedAuthLoginEntryUrl, looksLikeUnifiedAuthLoginHtml;

part 'unified_auth_challenge.dart';

bool confirmsCasSessionRejection(
  Response<dynamic> response,
  String html, {
  bool localSessionExpected = false,
}) {
  final uri = response.realUri;
  if (response.statusCode != 200 ||
      uri.origin != 'https://newca.zjxu.edu.cn' ||
      !isUnifiedAuthLoginEntryUrl(uri.toString())) {
    return false;
  }
  if (!looksLikeUnifiedAuthLoginHtml(html)) return false;
  if (localSessionExpected) return true;
  final cookie = response.requestOptions.headers[io.HttpHeaders.cookieHeader];
  return cookie is String &&
      RegExp(r'(?:^|;\s*)(?:TGC|CASTGC)=[^;\s]+').hasMatch(cookie);
}

bool urlHasCasTicket(String location) {
  if (location.isEmpty) return false;
  final uri = Uri.tryParse(location);
  if (uri == null) return false;
  final ticket = uri.queryParameters['ticket'] ?? '';
  if (ticket.isEmpty) return false;
  return ticket.startsWith('ST-');
}

/// 统一认证「已确认过期」后的条件收敛结果。
///
/// 调用方据此决定是否提示用户：只有旧会话确实被收敛（持久撤销或条件清理
/// 旧内存）时才提示；被显式登出、换号或新登录取代时绝不提示，也不得撤销新会话。
enum ExpiredSessionRevocation {
  /// 持久会话已按条件撤销，旧内存身份同步清理。
  revoked,

  /// 没有可信 epoch：只条件清理了旧内存身份，持久会话未动。
  clearedInMemoryOnly,

  /// 旧身份已被显式登出、换号或新登录取代，本次未做任何改动。
  superseded,

  /// 条件撤销调用失败（网络代次变化或持久化异常），状态未定。
  failed,
}

bool isUnifiedAuthAuthenticatedUrl(String currentUrl) {
  final raw = currentUrl.trim();
  if (raw.isEmpty) return false;

  final uri = Uri.tryParse(raw);
  if (uri == null) return false;
  if (isUnifiedAuthLoginEntryUrl(currentUrl)) return false;

  final host = uri.host.toLowerCase();
  final path = uri.path.toLowerCase();
  if (host.isEmpty) {
    return path.contains('/casclient/login');
  }
  if (host == 'newca.zjxu.edu.cn') {
    return path.contains('/casclient/login');
  }
  return host == 'mobilehall.zjxu.edu.cn' ||
      host == 'app.xiaoyuan.ccb.com' ||
      host == 'libapp.zjxu.edu.cn';
}

String? extractUnifiedAuthServiceUrl(String currentUrl) {
  final raw = currentUrl.trim();
  if (raw.isEmpty) return null;

  final uri = Uri.tryParse(raw);
  if (uri == null || !isUnifiedAuthLoginEntryUrl(raw)) return null;

  final serviceUrl = uri.queryParameters['service']?.trim();
  if (serviceUrl == null || serviceUrl.isEmpty) return null;
  return serviceUrl;
}

sealed class UnifiedAuthLoginResult {
  const UnifiedAuthLoginResult();
}

class UnifiedAuthLoginSuccess extends UnifiedAuthLoginResult {
  const UnifiedAuthLoginSuccess({this.receipt});

  /// 自动恢复路径下**真实**提交产出的 typed receipt；人工登录或已有可信
  /// cookie 短路成功均为 null（短路绝不在自动路径伪造提交）。
  final SessionCommitResult? receipt;
}

class UnifiedAuthLoginFailure extends UnifiedAuthLoginResult {
  UnifiedAuthLoginFailure(this.message, {this.kind = AuthFailureKind.unknown});

  final String message;

  /// 失败分类；默认 [AuthFailureKind.unknown]，不得被当作密码错误或自动重试。
  final AuthFailureKind kind;
}

class UnifiedAuthCaptchaException implements AuthFailureException {
  UnifiedAuthCaptchaException(
    this.message, {
    this.failureKind = AuthFailureKind.captchaLoadFailed,
  });

  final String message;
  @override
  final AuthFailureKind failureKind;

  @override
  String toString() => message;
}

class UnifiedAuthIncompleteSessionException implements AuthFailureException {
  UnifiedAuthIncompleteSessionException(
    this.message, {
    this.failureKind = AuthFailureKind.protocolParseError,
  });

  final String message;
  @override
  final AuthFailureKind failureKind;

  @override
  String toString() => message;
}

class _UnifiedAuthLoginContext {
  const _UnifiedAuthLoginContext({
    required this.serviceUrl,
    required this.lt,
    required this.execution,
    required this.actionUri,
  });

  final String serviceUrl;
  final String lt;
  final String execution;
  final Uri actionUri;
}

/// 验证码事务私有快照：绑定**独立网络会话**（isolated jar/dio）与表单字段，
/// 提交时只使用这一份，禁止重新初始化。
class _UnifiedAuthChallengeContext {
  const _UnifiedAuthChallengeContext({
    required this.serviceUrl,
    required this.lt,
    required this.execution,
    required this.actionUri,
    required this.session,
    required this.expectedEpoch,
  });

  final String serviceUrl;
  final String lt;
  final String execution;
  final Uri actionUri;
  final IsolatedAuthSession session;

  /// prepare 时捕获的持久会话 epoch；提交必须使用它做条件提交，
  /// **不得**在提交时重新读取当前 epoch（否则跨 isolate 撤销会被绕过）。
  final int expectedEpoch;
}

class UnifiedAuthService extends ChangeNotifier {
  UnifiedAuthService._();
  static final UnifiedAuthService instance = UnifiedAuthService._();

  static const defaultServiceUrl =
      'https://newca.zjxu.edu.cn/casClient/login/ydd';

  static const _newcaOrigin = 'https://newca.zjxu.edu.cn';
  static const _serviceHallOrigin = 'https://mobilehall.zjxu.edu.cn';
  static const _paymentOrigin = 'https://app.xiaoyuan.ccb.com';
  static const _libraryOrigin = 'https://libapp.zjxu.edu.cn';
  static const _requestTimeout = Duration(seconds: 12);

  CookieManager? _cookieManager;

  Dio get _dio => DioClient.instance.unifiedAuthDio;
  PersistCookieJar get _cookieJar => DioClient.instance.unifiedAuthCookieJar;

  bool _sessionActive = false;
  String? currentAccount;

  /// 身份修订号：login/logout 时递增，供 restore/validate 丢弃过期结果。
  int _sessionRevision = 0;
  int _durableEpoch = 0;

  /// 对外只读身份修订号，供其他模块（如私人缓存、自动恢复）判定账号/epoch
  /// 是否变化；只增不减，不改变 [notifyListeners] 契约。
  int get sessionRevision => _sessionRevision;

  int get durableEpoch => _durableEpoch;

  bool get hasCustomSessionValidator => debugSessionValidator != null;

  final CaptchaChallengeStore<_UnifiedAuthChallengeContext> _captchaChallenges =
      CaptchaChallengeStore<_UnifiedAuthChallengeContext>();
  final CaptchaChallengeStore<_UnifiedAuthChallengeContext>
  _automaticCaptchaChallenges =
      CaptchaChallengeStore<_UnifiedAuthChallengeContext>();

  CaptchaChallengeStore<_UnifiedAuthChallengeContext> _challengeStore({
    required bool automatic,
  }) => automatic ? _automaticCaptchaChallenges : _captchaChallenges;

  void _invalidateAllChallenges() {
    _captchaChallenges.invalidate();
    _automaticCaptchaChallenges.invalidate();
  }

  void _touchSessionRevision() => _sessionRevision++;

  /// 同状态不 bump；空白账号不得写成已登录。
  void _applySessionIdentity({
    required bool active,
    String? account,
    bool forceRevision = false,
  }) {
    final trimmed = account?.trim();
    final nextActive = active && trimmed != null && trimmed.isNotEmpty;
    final nextAccount = nextActive ? trimmed : null;
    if (_sessionActive == nextActive &&
        currentAccount == nextAccount &&
        !forceRevision) {
      return;
    }
    _touchSessionRevision();
    _sessionActive = nextActive;
    currentAccount = nextAccount;
    // 身份变化：已备好的验证码事务（人工与自动两条通道）立即失效。
    _invalidateAllChallenges();
  }

  /// 供 part 扩展在登录提交成功后触发通知（extension 不能直接调用
  /// protected 的 [notifyListeners]）。
  void _notifyLoginSuccess() => notifyListeners();

  Future<void>? _cookieSyncFuture;
  final Map<String, Future<bool?>> _sessionValidationFutures = {};
  final Map<String, bool> _sessionValidationSyncWebViewCookies = {};
  final Map<String, bool> _sessionValidationRevokeOnInvalid = {};

  bool get isLoggedIn {
    final account = currentAccount?.trim();
    return _sessionActive && account != null && account.isNotEmpty;
  }

  /// 当前已验证的统一认证账号（trim 后）；未登录 / 空白账号一律 null（fail closed）。
  String? get verifiedAccount {
    if (!isLoggedIn) return null;
    final account = currentAccount?.trim();
    return (account == null || account.isEmpty) ? null : account;
  }

  Future<bool> prepareLogin({
    String serviceUrl = defaultServiceUrl,
    bool automatic = false,
    CancelToken? cancelToken,
  }) async {
    if (!isLoggedIn) {
      await restoreSession(syncWebViewCookies: false);
    }
    cancelToken.throwIfCancelled();
    if (isLoggedIn) return true;
    final origin = automatic
        ? AuthRequestOrigin.automatic
        : AuthRequestOrigin.manual;
    await AuthRateLimiter.instance.check(
      AuthRecoveryDomain.cas,
      account: currentAccount,
      origin: origin,
    );
    try {
      final context = await _refreshLoginContext(
        serviceUrl,
        origin: origin,
        cancelToken: cancelToken,
      );
      return isLoggedIn && context.lt.isEmpty && context.execution.isEmpty;
    } on UnifiedAuthIncompleteSessionException catch (error) {
      AppLogger.instance.auth(LogLevel.warn, error.message);
      return false;
    }
  }

  Future<bool?> validateSession({
    String serviceUrl = defaultServiceUrl,
    bool syncWebViewCookies = true,
    bool revokeOnInvalid = true,
  }) {
    if (!isLoggedIn) return Future.value(false);

    final validationKey = '$serviceUrl#$_sessionRevision';
    final existing = _sessionValidationFutures[validationKey];
    if (existing != null) {
      _sessionValidationSyncWebViewCookies[validationKey] =
          (_sessionValidationSyncWebViewCookies[validationKey] ?? false) |
          syncWebViewCookies;
      _sessionValidationRevokeOnInvalid[validationKey] =
          (_sessionValidationRevokeOnInvalid[validationKey] ?? false) |
          revokeOnInvalid;
      return existing;
    }

    _sessionValidationSyncWebViewCookies[validationKey] = syncWebViewCookies;
    _sessionValidationRevokeOnInvalid[validationKey] = revokeOnInvalid;
    final future = _validateSessionInner(
      serviceUrl: serviceUrl,
      validationKey: validationKey,
    );
    _sessionValidationFutures[validationKey] = future;
    return future.whenComplete(() {
      if (identical(_sessionValidationFutures[validationKey], future)) {
        _sessionValidationFutures.remove(validationKey);
        _sessionValidationSyncWebViewCookies.remove(validationKey);
        _sessionValidationRevokeOnInvalid.remove(validationKey);
      }
    });
  }

  /// 登出清理失败不影响调用方的失效结论。
  Future<void> _markLoggedOutBestEffort() async {
    try {
      await markLoggedOut();
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '统一认证登出清理失败（不影响失效判定）',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<bool?> _validateSessionInner({
    required String serviceUrl,
    required String validationKey,
  }) async {
    final revisionAtStart = _sessionRevision;
    try {
      final validator = debugSessionValidator;
      if (validator != null) {
        final result = await validator(serviceUrl);
        if (revisionAtStart != _sessionRevision) return null;
        if (result == false &&
            (_sessionValidationRevokeOnInvalid[validationKey] ?? false)) {
          await _markLoggedOutBestEffort();
        }
        return result;
      }

      await DioClient.instance.ensureInitialized();
      final loginUri = _buildLoginUri(serviceUrl);
      final response = await _sendWithProxyFallback<String>(
        label: '统一认证会话校验',
        request: (dio, token) => dio.getUri<String>(
          loginUri,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': loginUri.toString()},
          ),
        ),
      );

      final statusCode = response.statusCode ?? 0;
      final location = response.headers.value('location') ?? '';
      final html = response.data ?? '';
      // Fail-closed：只有明确签发 ST 票据或 302/303 跳向受信已认证业务入口
      // 才证明 CAS 会话有效；任意未知 200（如门户/维护/拦截页）绝不能当作有效。
      final hasActiveSession =
          (statusCode == 302 || statusCode == 303) &&
          (urlHasCasTicket(location) ||
              isUnifiedAuthAuthenticatedUrl(
                _resolveUri(loginUri, location).toString(),
              ));

      if (!hasActiveSession) {
        if (!confirmsCasSessionRejection(
          response,
          html,
          localSessionExpected: isLoggedIn,
        )) {
          return null;
        }
        if (revisionAtStart != _sessionRevision) return null;
        final shouldRevoke =
            _sessionValidationRevokeOnInvalid[validationKey] ?? false;
        AppLogger.instance.auth(
          LogLevel.warn,
          shouldRevoke ? '统一认证会话已失效，标记登出' : '统一认证会话已失效，保留身份等待静默恢复',
        );
        if (shouldRevoke) {
          await _markLoggedOutBestEffort();
        }
        return false;
      }

      if (location.isNotEmpty) {
        try {
          await _followRedirectChain(loginUri, location);
        } catch (error, stackTrace) {
          AppLogger.instance.auth(
            LogLevel.warn,
            '统一认证会话校验下游票据兑换失败',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }

      if (revisionAtStart != _sessionRevision) return null;
      if (!isLoggedIn) return null;

      // 探测不提交新身份纪元。只有真实登录交换才推进 epoch。
      if (_sessionValidationSyncWebViewCookies['$serviceUrl#$revisionAtStart'] ==
          true) {
        unawaited(_syncCookiesToWebViewSafely());
      }
      return true;
    } on DioException catch (error) {
      final vpnHint = await _buildVpnTroubleshootingHint();
      AppLogger.instance.auth(
        LogLevel.error,
        '统一认证会话校验失败: ${error.type} ${error.message}$vpnHint',
      );
      return null;
    } catch (error) {
      final vpnHint = await _buildVpnTroubleshootingHint();
      AppLogger.instance.auth(LogLevel.error, '统一认证会话校验异常: $error$vpnHint');
      return null;
    }
  }

  Future<String> _buildVpnTroubleshootingHint() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (!results.contains(ConnectivityResult.vpn)) return '';
      return '。检测到 VPN/TUN，请在 Mihomo 中排除 edu.zjxu.jxucampushub，或将 *.zjxu.edu.cn 设为 DIRECT';
    } catch (_) {
      return '';
    }
  }

  Future<Response<T>> _sendWithProxyFallback<T>({
    required String label,
    required Future<Response<T>> Function(Dio dio, CancelToken token) request,
    CancelToken? cancelToken,
  }) => sendWithSystemProxyFallback<T>(
    primary: _dio,
    createFallback: () => createSystemProxyFallbackDio(
      template: _dio,
      jar: _cookieJar,
      responseOriginOnly: true,
      adapterOverride: debugProxyFallbackAdapter,
    ),
    label: label,
    request: request,
    cancelToken: cancelToken,
    timeout: debugRequestTimeout ?? _requestTimeout,
  );

  Future<Uint8List> fetchCaptcha({
    String serviceUrl = defaultServiceUrl,
    CancelToken? cancelToken,
  }) async {
    // 兼容包装：走 challenge 事务准备，手动 UI 只消费图片字节。
    try {
      final challenge = await prepareCaptchaChallenge(
        serviceUrl: serviceUrl,
        cancelToken: cancelToken,
      );
      return challenge.bytes;
    } on UnifiedAuthIncompleteSessionException catch (error) {
      throw UnifiedAuthCaptchaException(
        error.message,
        failureKind: error.failureKind,
      );
    }
  }

  Future<UnifiedAuthLoginResult> login(
    String username,
    String password,
    String captcha, {
    String serviceUrl = defaultServiceUrl,
    String? challengeId,
    CancelToken? cancelToken,
  }) async {
    if (challengeId != null) {
      return submitCaptchaChallenge(
        challengeId: challengeId,
        username: username,
        password: password,
        captcha: captcha,
        cancelToken: cancelToken,
      );
    }
    // 兼容路径：只引用「当前」challenge（由 fetchCaptcha/prepare 发出），
    // 绝不重新初始化上下文。没有当前 challenge 即视为过期。
    cancelToken.throwIfCancelled();
    final revisionAtStart = _sessionRevision;
    final attempt = _captchaChallenges.consumeCurrent(
      accountRevision: revisionAtStart,
    );
    if (attempt == null) {
      return UnifiedAuthLoginFailure(
        '验证码已失效，请刷新后重试',
        kind: AuthFailureKind.staleOperation,
      );
    }
    return _submitUnifiedLogin(
      context: attempt.context,
      username: username,
      password: password,
      captcha: captcha,
      revisionAtStart: revisionAtStart,
      attemptGeneration: attempt.generation,
      cancelToken: cancelToken,
    );
  }

  Future<void> syncCookiesToWebView() async {
    debugWebViewCookieSyncCalls++;
    final existing = _cookieSyncFuture;
    if (existing != null) {
      await existing;
      return;
    }

    final future = _syncCookiesToWebViewInternal();
    _cookieSyncFuture = future;
    try {
      await future;
    } finally {
      if (identical(_cookieSyncFuture, future)) {
        _cookieSyncFuture = null;
      }
    }
  }

  /// 同步 [targetUrl] 所需 Cookie；目标 host 写入失败向上抛。
  Future<void> syncCookiesToWebViewForUrl(
    String targetUrl, {
    bool verify = false,
  }) async {
    final override = debugSyncCookiesToWebViewForUrlOverride;
    if (override != null) {
      await override(targetUrl);
      return;
    }
    await syncCookiesToWebView();

    final manager = _cookieManager ??= CookieManager.instance();
    final uri = Uri.parse(targetUrl);
    await WebViewCookieSync.syncFromJar(
      cookieManager: manager,
      cookieJar: _cookieJar,
      uris: [uri],
      verify: verify,
      allowParentDomainCleanup: true,
      onStrictError: (message) => throw StateError(message),
      onBestEffortError: (message, error) =>
          AppLogger.instance.auth(LogLevel.error, '$message: $error'),
    );
  }

  Future<void> _syncCookiesToWebViewInternal() async {
    await DioClient.instance.ensureInitialized();
    final manager = _cookieManager ??= CookieManager.instance();
    // loadForRequest 需要带 path 的完整 URI 才能匹配到子路径 cookie
    final uris = [
      Uri.parse('$_newcaOrigin/cas/login'),
      Uri.parse('$_serviceHallOrigin/webroot/decision/view/form'),
      Uri.parse(_paymentOrigin),
      Uri.parse('$_libraryOrigin/Info/Thirdparty/ssoFromDingDing'),
    ];

    await WebViewCookieSync.syncFromJar(
      cookieManager: manager,
      cookieJar: _cookieJar,
      uris: uris,
      allowParentDomainCleanup: true,
      onBestEffortError: (message, error) =>
          AppLogger.instance.auth(LogLevel.error, '$message: $error'),
    );
  }

  Future<void> recordExplicitLogout() =>
      AuthOperationCoordinator.instance.recordLogout(
        AuthRecoveryDomain.cas,
        kind: AuthLogoutKind.explicitUserLogout,
      );

  Future<void> markLoggedOut() async {
    await revokeSession();
  }

  Future<bool> revokeSession({int? expectedEpoch}) async {
    final revision = _sessionRevision;
    final revoked = await AuthSessionPersistence.instance.revoke(
      CredentialSessionDomain.unified,
      expectedEpoch: expectedEpoch,
    );
    if (!revoked || _sessionRevision != revision) return revoked;
    _touchSessionRevision();
    _sessionActive = false;
    currentAccount = null;
    _invalidateAllChallenges();
    notifyListeners();
    await _clearWebViewCasCookies();
    return true;
  }

  /// 读取统一认证持久 epoch；读失败返回 `-1`，调用方不得据此无条件撤销。
  Future<int> durableUnifiedEpochOrUnknown() async {
    try {
      return await AuthSessionPersistence.instance.readEpoch(
        CredentialSessionDomain.unified,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '统一认证持久 epoch 读取失败',
        error: error,
        stackTrace: stackTrace,
      );
      return -1;
    }
  }

  /// 仅在当前内存身份与持久 epoch 都仍属于本次失效会话时撤销。
  ///
  /// 用于业务侧已拿到明确 CAS 过期证据、但无法静默恢复的场景；显式登出、
  /// 换号或同账号旁路重登会推进 revision/epoch，本方法自动 no-op。
  Future<ExpiredSessionRevocation> revokeExpiredSessionIfCurrent({
    required int revision,
    String? account,
    required int expectedEpoch,
  }) async {
    final owner = account?.trim() ?? '';
    if (owner.isEmpty ||
        _sessionRevision != revision ||
        (currentAccount?.trim() ?? '') != owner) {
      return ExpiredSessionRevocation.superseded;
    }
    if (expectedEpoch < 0) {
      final cleared = _clearExpiredSessionInMemory(
        revision: revision,
        owner: owner,
      );
      return cleared
          ? ExpiredSessionRevocation.clearedInMemoryOnly
          : ExpiredSessionRevocation.superseded;
    }
    bool revoked;
    try {
      revoked = await AuthSessionPersistence.instance.revoke(
        CredentialSessionDomain.unified,
        expectedEpoch: expectedEpoch,
      );
    } on NetworkEpochChanged {
      rethrow;
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '统一认证过期条件撤销失败',
        error: error,
        stackTrace: stackTrace,
      );
      return ExpiredSessionRevocation.failed;
    }
    if (!revoked) return ExpiredSessionRevocation.superseded;
    final cleared = _clearExpiredSessionInMemory(
      revision: revision,
      owner: owner,
    );
    if (!cleared) {
      // 持久撤销成功后、清理内存前出现了同账号旁路重登：新会话属于更高
      // epoch，保留其内存与 WebView Cookie，不把新登录当成旧过期。
      return ExpiredSessionRevocation.superseded;
    }
    await _clearWebViewCasCookies();
    return ExpiredSessionRevocation.revoked;
  }

  bool _clearExpiredSessionInMemory({
    required int revision,
    required String owner,
  }) {
    if (_sessionRevision != revision ||
        (currentAccount?.trim() ?? '') != owner) {
      return false;
    }
    _touchSessionRevision();
    _sessionActive = false;
    currentAccount = null;
    _invalidateAllChallenges();
    notifyListeners();
    return true;
  }

  Future<void> _clearWebViewCasCookies() async {
    try {
      final manager = _cookieManager ??= CookieManager.instance();
      const origins = [
        'https://newca.zjxu.edu.cn/',
        'https://newca.zjxu.edu.cn/cas/',
      ];
      for (final rootUrl in origins) {
        final cookies = await manager.getCookies(url: WebUri(rootUrl));
        for (final cookie in cookies) {
          final domain = (cookie.domain ?? '').trim();
          if (domain.startsWith('.zjxu.edu.cn') || domain == 'zjxu.edu.cn') {
            continue;
          }
          final cookiePath = (cookie.path ?? '').trim().isNotEmpty
              ? cookie.path!.trim()
              : '/';
          final domainsToDelete = <String?>{
            null,
            if (domain.isNotEmpty) domain,
            'newca.zjxu.edu.cn',
          };
          for (final candidate in domainsToDelete) {
            await manager.deleteCookie(
              url: WebUri(rootUrl),
              name: cookie.name,
              domain: candidate,
              path: cookiePath,
            );
          }
        }
      }
      await WebViewCookieBridge.instance.flush(probeUrls: origins);
    } catch (_) {}
  }

  /// 冷恢复会话元数据。同账号不通知；revision 漂移则丢弃本次读取。
  Future<void> restoreSession({
    bool syncWebViewCookies = true,
    bool clearIfInactive = false,
  }) async {
    final revisionAtRead = _sessionRevision;
    final loader = debugSessionMetadataLoader;
    final account = loader != null
        ? await loader()
        : await CredentialStore.instance.loadUnifiedAuthSession();
    if (revisionAtRead != _sessionRevision) {
      AppLogger.instance.auth(LogLevel.debug, '统一认证冷恢复放弃：存储读取期间登录态已变化');
      return;
    }
    final trustedAccount = account?.trim();
    if (trustedAccount == null || trustedAccount.isEmpty) {
      if (clearIfInactive && isLoggedIn) {
        _durableEpoch = 0;
        _applySessionIdentity(active: false, account: null);
        notifyListeners();
      }
      return;
    }
    final durableState = await AuthSessionPersistence.instance.read(
      CredentialSessionDomain.unified,
    );
    if (revisionAtRead != _sessionRevision) {
      AppLogger.instance.auth(LogLevel.debug, '统一认证冷恢复放弃：存储读取期间登录态已变化');
      return;
    }
    final adoptedEpoch = durableState.account == trustedAccount
        ? durableState.epoch
        : _durableEpoch;
    final durableEpochChanged =
        adoptedEpoch > 0 && adoptedEpoch != _durableEpoch;
    final identityChanged = currentAccount != trustedAccount || !isLoggedIn;
    if (durableEpochChanged) {
      _durableEpoch = adoptedEpoch;
      if (!identityChanged) {
        _touchSessionRevision();
      }
    }
    _applySessionIdentity(active: true, account: trustedAccount);
    if (syncWebViewCookies) {
      unawaited(_syncCookiesToWebViewSafely());
    }
    if (identityChanged || durableEpochChanged) {
      notifyListeners();
    }
  }

  /// 只清 CAS host Cookie，不过 `delete(uri, true)`（会误删 `.zjxu.edu.cn`）。
  Future<void> _clearCasOriginCookies() async {
    final origin = Uri.parse('$_newcaOrigin/');
    await _cookieJar.delete(origin);
    final host = origin.host;
    final expired = <io.Cookie>[];
    for (final domain in [host, '.$host']) {
      final paths = _cookieJar.domainCookies[domain];
      if (paths == null) continue;
      for (final pathEntry in paths.entries) {
        for (final name in pathEntry.value.keys) {
          expired.add(
            io.Cookie(name, '')
              ..domain = host
              ..path = pathEntry.key
              ..expires = DateTime.fromMillisecondsSinceEpoch(0),
          );
        }
      }
    }
    if (expired.isEmpty) return;
    await _cookieJar.saveFromResponse(origin, expired);
  }

  Future<void> _syncCookiesToWebViewSafely() async {
    try {
      await syncCookiesToWebView();
    } catch (error) {
      AppLogger.instance.auth(LogLevel.error, '统一认证 Cookie 延迟同步失败: $error');
    }
  }

  Future<_UnifiedAuthLoginContext> _refreshLoginContext(
    String serviceUrl, {
    required AuthRequestOrigin origin,
    CancelToken? cancelToken,
  }) async {
    // 重新获取登录页会刷新 lt/execution；兼容 path 仅失效人工通道，不波及自动恢复通道。
    _captchaChallenges.invalidate();
    if (isLoggedIn) {
      return _UnifiedAuthLoginContext(
        serviceUrl: serviceUrl,
        lt: '',
        execution: '',
        actionUri: _buildLoginUri(serviceUrl),
      );
    }

    await DioClient.instance.ensureInitialized();
    cancelToken.throwIfCancelled();
    final revisionAtStart = _sessionRevision;
    final accountAtStart = currentAccount;
    if (!isLoggedIn) {
      await _clearCasOriginCookies();
    }
    cancelToken.throwIfCancelled();
    if (revisionAtStart != _sessionRevision) {
      AppLogger.instance.auth(LogLevel.debug, '统一认证登录上下文放弃：清 Cookie 期间登录态已变化');
      throw UnifiedAuthIncompleteSessionException('统一认证登录上下文已过期，请重试');
    }
    if (isLoggedIn) {
      return _UnifiedAuthLoginContext(
        serviceUrl: serviceUrl,
        lt: '',
        execution: '',
        actionUri: _buildLoginUri(serviceUrl),
      );
    }
    final loginUri = _buildLoginUri(serviceUrl);
    final response = await _sendWithProxyFallback<String>(
      label: '统一认证登录上下文',
      cancelToken: cancelToken,
      request: (dio, token) => dio.getUri<String>(
        loginUri,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (s) => s != null && s < 1000,
          headers: {'Referer': loginUri.toString()},
        ),
      ),
    );

    cancelToken.throwIfCancelled();
    if (revisionAtStart != _sessionRevision) {
      AppLogger.instance.auth(LogLevel.debug, '统一认证登录上下文放弃：等待期间登录态已变化');
      throw UnifiedAuthIncompleteSessionException('统一认证登录上下文已过期，请重试');
    }

    final statusCode = response.statusCode ?? 0;
    await AuthRateLimiter.instance.enforceResponseRateLimit(
      response,
      domain: AuthRecoveryDomain.cas,
      account: accountAtStart,
      origin: origin,
      stage: 'cas_prepare_login',
    );
    final location = response.headers.value('location') ?? '';
    if ((statusCode == 302 || statusCode == 303) && location.isNotEmpty) {
      final reference = Uri.tryParse(location);
      final redirectUri = reference == null
          ? null
          : loginUri.resolveUri(reference);
      if (redirectUri == null ||
          redirectUri.scheme != 'https' ||
          redirectUri.port != 443 ||
          redirectUri.userInfo.isNotEmpty ||
          !isUnifiedAuthLoginEntryUrl(redirectUri.toString())) {
        AppLogger.instance.auth(LogLevel.warn, '统一认证已有未知身份 session，拒绝写成已登录');
        throw UnifiedAuthIncompleteSessionException('统一认证会话身份未知，请刷新后重试');
      }
      // 302 回到 /cas/login，需要跟随获取登录页面
      final redirectUrl = redirectUri.toString();
      final casResp = await _sendWithProxyFallback<String>(
        label: '统一认证登录页重定向',
        cancelToken: cancelToken,
        request: (dio, token) => dio.get<String>(
          redirectUrl,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': loginUri.toString()},
          ),
        ),
      );
      await AuthRateLimiter.instance.enforceResponseRateLimit(
        casResp,
        domain: AuthRecoveryDomain.cas,
        account: accountAtStart,
        origin: origin,
        stage: 'cas_prepare_login_redirect',
      );
      cancelToken.throwIfCancelled();
      if (revisionAtStart != _sessionRevision) {
        AppLogger.instance.auth(LogLevel.debug, '统一认证登录上下文放弃：登录页重定向期间登录态已变化');
        throw UnifiedAuthIncompleteSessionException('统一认证登录上下文已过期，请重试');
      }
      if (casResp.statusCode != 200) {
        throw UnifiedAuthIncompleteSessionException('统一认证登录页加载失败，请重试');
      }
      final html = casResp.data ?? '';
      final (lt, execution, action) = _parseLoginForm(html);
      final context = _UnifiedAuthLoginContext(
        serviceUrl: serviceUrl,
        lt: lt,
        execution: execution,
        actionUri: _resolveUri(redirectUri, action),
      );

      return context;
    }

    if (statusCode != 200) {
      throw UnifiedAuthIncompleteSessionException('统一认证登录页加载失败，请重试');
    }
    final html = response.data ?? '';
    final (lt, execution, action) = _parseLoginForm(html);
    final context = _UnifiedAuthLoginContext(
      serviceUrl: serviceUrl,
      lt: lt,
      execution: execution,
      actionUri: _resolveUri(loginUri, action),
    );

    return context;
  }

  Uri _buildLoginUri(String serviceUrl) {
    return Uri.parse('$_newcaOrigin/cas/login')
        .replace(queryParameters: {'service': serviceUrl});
  }

  Uri _resolveUri(Uri baseUri, String location) {
    if (location.isEmpty) return baseUri;
    final resolved = Uri.tryParse(location);
    if (resolved == null) return baseUri;
    if (resolved.hasScheme) return resolved;
    return baseUri.resolveUri(resolved);
  }

  Future<void> _followRedirectChain(
    Uri baseUri,
    String location, {
    CancelToken? cancelToken,
  }) async {
    var nextUri = _resolveUri(baseUri, location);
    for (var i = 0; i < 8; i++) {
      // CAS 完成认证后会把 service ticket 挂到下游 URL 上；这个
      // URL 必须真正 GET 一次，目标服务才能兑换 ticket 并建立自己的
      // 会话 Cookie。不能按 host 截断，因为 WebVPN 与 casClient 本身就是
      // 合法的下游目标。只有重定向链确实回到了不带有效 ticket 的
      // CAS 登录入口时才停止，避免登录页循环；for 上限继续防护其他循环。
      final nextUrl = nextUri.toString();
      if (isUnifiedAuthLoginEntryUrl(nextUrl) && !urlHasCasTicket(nextUrl)) {
        AppLogger.instance.auth(LogLevel.debug, '统一认证重定向链: 回到 CAS 登录入口，停止跟随');
        return;
      }

      final response = await _sendWithProxyFallback<String>(
        label: '统一认证重定向链',
        cancelToken: cancelToken,
        request: (dio, token) => dio.getUri<String>(
          nextUri,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': baseUri.toString()},
          ),
        ),
      );

      final redirect = response.headers.value('location') ?? '';
      if (redirect.isEmpty) return;
      nextUri = _resolveUri(nextUri, redirect);
    }
  }

  @visibleForTesting
  bool isLoginSuccess(int? statusCode, String location, String html) {
    if (statusCode == 302 || statusCode == 303) {
      return isUnifiedAuthAuthenticatedUrl(location) ||
          urlHasCasTicket(location);
    }

    if (statusCode != 200) return false;
    final lowerHtml = html.toLowerCase();
    if (looksLikeUnifiedAuthLoginHtml(lowerHtml)) return false;
    return lowerHtml.contains('登录中') ||
        lowerHtml.contains('/oauth/forward/') ||
        lowerHtml.contains('casclient/login');
  }

  @visibleForTesting
  String extractLoginFailureMessage(String html) {
    final match = RegExp(
      r'''id=["']msg["'][^>]*>([\s\S]*?)</[^>]+>''',
      caseSensitive: false,
    ).firstMatch(html);
    final message = _decodeHtmlEntities(
      (match?.group(1) ?? '').replaceAll(RegExp(r'<[^>]+>'), '').trim(),
    );
    if (message.isNotEmpty) return message;

    return switch (AuthFailureClassifier.fromLoginHtml(html)) {
      AuthFailureKind.invalidCredentials => '一卡通账号或密码错误，请检查后重试',
      AuthFailureKind.captchaRejected => '验证码错误或已过期，请刷新后重试',
      _ => '统一认证登录失败，请检查账号、密码和验证码',
    };
  }

  (String, String, String) _parseLoginForm(String html) {
    final forms = html_parser.parse(html).querySelectorAll('form');
    final form =
        forms.where((f) => f.id == 'fm1').firstOrNull ??
        forms
            .where((f) => f.querySelector('input[name="execution"]') != null)
            .firstOrNull;
    String value(String name) =>
        form
            ?.querySelector('input[name="$name"]')
            ?.attributes['value']
            ?.trim() ??
        '';
    return (value('lt'), value('execution'), form?.attributes['action'] ?? '');
  }

  String _decodeHtmlEntities(String value) {
    return value
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&')
        .trim();
  }

  bool _isValidImage(Uint8List data) {
    if (data.length < 4) return false;
    if (data[0] == 0x89 &&
        data[1] == 0x50 &&
        data[2] == 0x4E &&
        data[3] == 0x47) {
      return true;
    }
    if (data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF) return true;
    if (data[0] == 0x47 && data[1] == 0x49 && data[2] == 0x46) return true;
    return false;
  }

  @visibleForTesting
  HttpClientAdapter? debugProxyFallbackAdapter;

  /// 测试用：缩短单次请求超时，避免超时用例真实等待 12 秒。
  @visibleForTesting
  Duration? debugRequestTimeout;

  @visibleForTesting
  Future<bool?> Function(String serviceUrl)? debugSessionValidator;

  @visibleForTesting
  Future<void> Function(String targetUrl)?
  debugSyncCookiesToWebViewForUrlOverride;

  @visibleForTesting
  Future<String?> Function()? debugSessionMetadataLoader;

  /// 测试用：真实发起 WebView cookie 同步的次数。自动恢复路径必须保持 0
  /// （`syncWebViewCookies: false`），人工登录默认仍会同步。
  @visibleForTesting
  int debugWebViewCookieSyncCalls = 0;

  @visibleForTesting
  void debugSetSession({required bool active, String? account}) {
    _applySessionIdentity(active: active, account: account);
  }

  @visibleForTesting
  void debugReset() {
    _sessionActive = false;
    currentAccount = null;
    _sessionRevision = 0;
    _cookieManager = null;
    _cookieSyncFuture = null;
    _sessionValidationFutures.clear();
    _sessionValidationSyncWebViewCookies.clear();
    _invalidateAllChallenges();
    debugSessionValidator = null;
    debugSessionMetadataLoader = null;
    debugProxyFallbackAdapter = null;
    debugRequestTimeout = null;
    debugSyncCookiesToWebViewForUrlOverride = null;
    debugWebViewCookieSyncCalls = 0;
  }
}
