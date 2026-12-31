import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math' as math;

import 'package:cookie_jar/cookie_jar.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:pointycastle/export.dart';

import '../logging/app_logger.dart';
import '../network/cancel_token_x.dart';
import '../network/dio_client.dart';
import '../network/network_epoch.dart';
import '../network/proxy_fallback.dart';
import '../network/route_failure.dart';
import '../network/webvpn_compat.dart';
import 'cas_routed_access.dart';
import 'academic_cas_sso_adapter.dart';
import 'academic_evaluation.dart';
import 'academic_request_identity.dart';
import 'auth_failure.dart';
import 'auth_operation_coordinator.dart';
import 'auth_rate_limiter.dart';
import 'auth_recovery_state_store.dart';
import 'auth_session_persistence.dart';
import 'captcha_challenge.dart';
import 'credential_store.dart';
import 'isolated_auth_session.dart';
import 'login_page_detection.dart';
import 'webview_cookie_sync.dart';

// 登录页 URL / HTML 判定的唯一实现在 login_page_detection.dart；这里 re-export
// 以保持既有 `import 'zhengfang_auth.dart'` 调用点不变。
export 'auth_rate_limiter.dart'
    show AuthRateLimitException, AuthRateLimiter, AuthRequestOrigin;
export 'login_page_detection.dart'
    show
        isZhengfangGatewayLoginUrl,
        isZhengfangLoginEntryUrl,
        looksLikeLoginExpiredMessage,
        looksLikeZhengfangLoginHtml;

part 'zhengfang_auth_webvpn.dart';
part 'zhengfang_auth_direct.dart';
part 'zhengfang_auth_challenge.dart';

bool isZhengfangAuthenticatedUrl(String currentUrl) {
  final normalizedUrl = currentUrl.trim().toLowerCase();
  if (normalizedUrl.isEmpty) return false;
  return normalizedUrl.contains('index_initmenu') ||
      normalizedUrl.contains('index_cxyhxxindex') ||
      normalizedUrl.contains('/xtgl/index');
}

/// 教务系统连接模式
enum ZhengfangMode {
  /// 直连教务系统 (校园网)
  direct,

  /// 通过 WebVPN 连接 (非校园网)
  webVpn,
}

sealed class LoginResult {
  const LoginResult();
}

class LoginSuccess extends LoginResult {
  const LoginSuccess({this.receipt});

  /// 自动恢复路径下**真实**提交产出的 typed receipt；人工登录或已有可信
  /// 会话短路成功均为 null（短路绝不在自动路径伪造提交）。
  final SessionCommitResult? receipt;
}

class LoginFailure extends LoginResult {
  final String message;

  /// 失败分类；默认 [AuthFailureKind.unknown]，不得被当作密码错误或自动重试。
  final AuthFailureKind kind;

  LoginFailure(this.message, {this.kind = AuthFailureKind.unknown});
}

/// Thrown when captcha loading fails due to network or server issues.
class CaptchaException implements AuthFailureException {
  final String message;
  @override
  final AuthFailureKind failureKind;
  CaptchaException(
    this.message, {
    this.failureKind = AuthFailureKind.captchaLoadFailed,
  });

  @override
  String toString() => message;
}

/// 教务验证码事务私有快照：绑定**独立网络会话**（isolated jar/dio）+ 表单
/// 上下文（csrftoken/模式），提交时只使用它，禁止重新 fetch。
class _ZhengfangChallengeContext {
  const _ZhengfangChallengeContext({
    required this.mode,
    required this.baseUrl,
    required this.loginPageUrl,
    required this.origin,
    required this.csrfToken,
    required this.timestampMs,
    required this.session,
    required this.expectedEpoch,
    required this.trace,
    this.indicatesLoggedIn = false,
  });

  /// 本事务**显式**绑定的连接模式：请求、cookie 源与提交目标 jar 都按它选，
  /// 不读全局 [ZhengfangAuth.mode]；提交成功后全局模式收敛到它。
  final ZhengfangMode mode;
  final String baseUrl;
  final String loginPageUrl;
  final String origin;
  final String csrfToken;
  final int timestampMs;
  final IsolatedAuthSession session;

  /// prepare 时捕获的持久会话 epoch；提交必须使用它做条件提交，
  /// **不得**在提交时重新读取当前 epoch。
  final int expectedEpoch;

  final _AcademicAuthTrace trace;

  /// 登录入口直接跳首页（已有网络会话，未绑定身份）。只属于本事务，
  /// 不再是跨事务共享的全局标志。
  final bool indicatesLoggedIn;
}

/// One sanitized trace spans all requests in a single academic captcha transaction.
class _AcademicAuthTrace {
  _AcademicAuthTrace({
    required this.mode,
    required this.sessionRevision,
    required this.accountRevision,
  }) : traceId = _fingerprint(
         '${DateTime.now().microsecondsSinceEpoch}:'
             '${math.Random.secure().nextInt(1 << 32)}',
         't',
       );

  final ZhengfangMode mode;
  final int sessionRevision;
  final int accountRevision;
  final String traceId;

  int _requestSequence = 0;
  int get requestSequence => _requestSequence;
  String _challengeFingerprint = 'pending';
  String _csrfFingerprint = 'none';
  bool? _csrfPresent;

  int beginRequest() => ++_requestSequence;

  void bindChallenge(String challengeId) {
    _challengeFingerprint = _fingerprint(challengeId, 'c');
  }

  void bindCsrf(String csrfToken) {
    _csrfPresent = csrfToken.isNotEmpty;
    _csrfFingerprint = csrfToken.isEmpty
        ? 'none'
        : _fingerprint(csrfToken, 's');
  }

  Future<Response<T>> send<T>({
    required IsolatedAuthSession session,
    required String stage,
    required String label,
    required Future<Response<T>> Function(Dio dio, CancelToken token) request,
    required String Function(Response<T> response) classify,
    CancelToken? cancelToken,
    int? attemptGeneration,
  }) async {
    final sequence = beginRequest();
    final cookieSnapshot = session.cookieStateSnapshot();
    final responseCountAtStart = session.cookieResponseCount;
    final stopwatch = Stopwatch()..start();
    try {
      final response = await session.send<T>(
        label: label,
        cancelToken: cancelToken,
        request: request,
      );
      stopwatch.stop();
      _record(
        stage: stage,
        session: session,
        sequence: sequence,
        cookieSnapshot: cookieSnapshot,
        responseCountAtStart: responseCountAtStart,
        status: response.statusCode,
        location: response.headers.value('location'),
        durationMs: stopwatch.elapsedMilliseconds,
        classification: classify(response),
        attemptGeneration: attemptGeneration,
      );
      return response;
    } on Object catch (error) {
      stopwatch.stop();
      final response = error is DioException ? error.response : null;
      _record(
        stage: stage,
        session: session,
        sequence: sequence,
        cookieSnapshot: cookieSnapshot,
        responseCountAtStart: responseCountAtStart,
        status: response?.statusCode,
        location: response?.headers.value('location'),
        durationMs: stopwatch.elapsedMilliseconds,
        classification: error is DioException
            ? AuthFailureClassifier.fromTransport(error).name
            : 'exception',
        attemptGeneration: attemptGeneration,
        cancellationReason: error is DioException && CancelToken.isCancel(error)
            ? 'cancel_token'
            : 'none',
        level: LogLevel.warn,
      );
      rethrow;
    }
  }

  void recordEvent({
    required String stage,
    required IsolatedAuthSession session,
    required String classification,
    int? attemptGeneration,
    String cancellationReason = 'none',
    String commitResult = 'not_applicable',
    LogLevel level = LogLevel.info,
  }) {
    _record(
      stage: stage,
      session: session,
      sequence: requestSequence,
      cookieSnapshot: session.cookieStateSnapshot(),
      responseCountAtStart: session.cookieResponseCount,
      classification: classification,
      attemptGeneration: attemptGeneration,
      cancellationReason: cancellationReason,
      commitResult: commitResult,
      level: level,
    );
  }

  void _record({
    required String stage,
    required IsolatedAuthSession session,
    required int sequence,
    required Object cookieSnapshot,
    required int responseCountAtStart,
    int? status,
    String? location,
    int? durationMs,
    required String classification,
    int? attemptGeneration,
    String cancellationReason = 'none',
    String commitResult = 'not_applicable',
    LogLevel level = LogLevel.info,
  }) {
    AppLogger.instance.auth(
      level,
      'academic_login_trace traceId=$traceId '
      'buildMode=${_buildMode()} authMode=${mode.name} requestStage=$stage '
      'requestSequence=$sequence attemptGeneration=${attemptGeneration ?? 'none'} '
      'sessionRevision=$sessionRevision accountRevision=$accountRevision '
      'challengeId=$_challengeFingerprint csrfPresent=${_csrfPresent == true} '
      'csrfFingerprint=$_csrfFingerprint '
      'cookieFingerprint=${session.cookieFingerprint} '
      'cookieChanged=${session.cookieStateChangedSince(cookieSnapshot)} '
      'cookieNames=${_safeNames(session.cookieNames)} '
      'setCookieNames=${_safeNames(session.setCookieNamesSince(responseCountAtStart))} '
      'httpStatus=${status ?? 'none'} redirectTarget=${_locationPathForLog(location ?? '')} '
      'requestDurationMs=${durationMs ?? 0} responseClassification=$classification '
      'cancellationReason=$cancellationReason commitResult=$commitResult',
    );
  }

  static String _fingerprint(String value, String prefix) {
    final digest = sha256.convert(utf8.encode(value)).toString();
    return '$prefix${digest.substring(0, 8)}x${digest.substring(8, 16)}';
  }

  static String _buildMode() => kReleaseMode
      ? 'release'
      : kProfileMode
      ? 'profile'
      : 'debug';

  static String _safeNames(List<String> names) => names.isEmpty
      ? 'none'
      : names
            .map((name) => name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_'))
            .join(',');
}

class ZhengfangAuth extends ChangeNotifier {
  ZhengfangAuth._();
  static final ZhengfangAuth instance = ZhengfangAuth._();

  static const _directOrigin = 'https://jwzx.zjxu.edu.cn';
  static const _directLoginPath = '/jwglxt/xtgl/login_slogin.html';
  static const _directBase = 'https://jwzx.zjxu.edu.cn/jwglxt';

  ZhengfangMode get mode => ZhengfangMode.direct;

  bool _sessionActive = false;
  String? currentStudentId;

  /// 最近一次已验证的离线缓存归属学号。
  ///
  /// 仅在用户主动退出登录（`logout` / `markLoggedOut` / `revokeSession`）
  /// 或切换账号时清空；后台 Cookie 过期 / 被动会话失效时保留，确保课表、
  /// 考试与桌面小组件始终本地优先可读。
  String? _retainedStudentId;

  /// 当前可用于读取本地离线缓存的学号（在线会话优先，被动过期时保留上次学号）。
  String? get retainedStudentId => verifiedStudentId ?? _retainedStudentId;

  /// 身份修订号：login/logout/切账号/恢复时递增，供调用方丢弃过期结果。
  int _sessionRevision = 0;

  bool _studentEvaluationRequired = false;
  String? _studentEvaluationUrl;

  /// 最近一次已确认的教务会话是否被学校强制评教拦住。
  bool get studentEvaluationRequired => _studentEvaluationRequired;

  /// 强制评教入口地址（可能为直连或 WebVPN 代理形态）。
  String? get studentEvaluationUrl => _studentEvaluationUrl;

  void markStudentEvaluationRequired({String? url}) {
    _studentEvaluationRequired = true;
    _studentEvaluationUrl = url;
  }

  void clearStudentEvaluationRequired() {
    _studentEvaluationRequired = false;
    _studentEvaluationUrl = null;
  }

  /// 对外只读身份修订号，供其他模块判定账号/epoch 是否变化；
  /// 不改变 [notifyListeners] 契约。
  int get sessionRevision => _sessionRevision;

  /// 验证码事务分两条互不干扰的通道：人工（登录页）与自动恢复（OCR）。
  /// 过去共用一个单槽，自动恢复 arm 会顶掉用户正在看的验证码，表现为
  /// 「验证码正常显示、提交却失败」。身份变化/登出仍同时失效两条通道。
  final CaptchaChallengeStore<_ZhengfangChallengeContext> _captchaChallenges =
      CaptchaChallengeStore<_ZhengfangChallengeContext>();
  final CaptchaChallengeStore<_ZhengfangChallengeContext>
  _automaticCaptchaChallenges =
      CaptchaChallengeStore<_ZhengfangChallengeContext>();

  CaptchaChallengeStore<_ZhengfangChallengeContext> _challengeStore({
    required bool automatic,
  }) => automatic ? _automaticCaptchaChallenges : _captchaChallenges;

  void _invalidateAllChallenges() {
    _captchaChallenges.invalidate();
    _automaticCaptchaChallenges.invalidate();
  }

  void _touchSessionRevision() => _sessionRevision++;

  /// 同状态不 bump、不 notify；空白身份不视为已登录。
  ///
  /// [forceRevision] 供「成功提交了一次新会话」的调用方使用：即使 active/account
  /// 与当前完全相同（同账号重登），也必须推进 [sessionRevision]，让此前捕获旧
  /// revision 的在途结果（含 guard 的旧失效响应）失效，绝不允许旧响应进入新会话。
  /// 普通重复状态通知保持默认 false（不 bump）。
  void _applySessionIdentity({
    required bool active,
    String? studentId,
    bool forceRevision = false,
    bool retainOfflineIdentity = false,
  }) {
    final trimmed = studentId?.trim();
    final nextActive = active && trimmed != null && trimmed.isNotEmpty;
    final nextStudentId = nextActive ? trimmed : null;
    final unchanged =
        _sessionActive == nextActive && currentStudentId == nextStudentId;
    if (unchanged && !forceRevision) {
      if (nextActive) {
        _retainedStudentId = nextStudentId;
      } else if (!retainOfflineIdentity) {
        _retainedStudentId = null;
      }
      return;
    }
    if (nextActive) {
      _retainedStudentId = nextStudentId;
    } else if (retainOfflineIdentity) {
      final previous = currentStudentId?.trim();
      if (previous != null && previous.isNotEmpty) {
        _retainedStudentId = previous;
      }
    } else {
      _retainedStudentId = null;
    }
    _touchSessionRevision();
    _sessionActive = nextActive;
    currentStudentId = nextStudentId;
    // 身份变化：已备好的验证码事务（两条通道）立即失效。
    _invalidateAllChallenges();
  }

  Dio get _dio => DioClient.instance.dio;

  /// 教务请求客户端（直连 `jwzx.zjxu.edu.cn`，携带 `zhengfangCookieJar`）。
  Dio get academicDio => DioClient.instance.dio;

  Dio academicDioForMode(ZhengfangMode mode) => mode == ZhengfangMode.webVpn
      ? DioClient.instance.unifiedAuthDio
      : academicDio;

  PersistCookieJar get _cookieJar => DioClient.instance.zhengfangCookieJar;

  void _notifyAuthListeners() => notifyListeners();

  Future<Response<T>> _sendWithProxyFallback<T>({
    required String label,
    required Future<Response<T>> Function(Dio dio, CancelToken token) request,
    CancelToken? cancelToken,
  }) {
    return sendWithSystemProxyFallback<T>(
      primary: _dio,
      createFallback: () =>
          createSystemProxyFallbackDio(template: _dio, jar: _cookieJar),
      label: label,
      request: request,
      cancelToken: cancelToken,
    );
  }

  String get _baseUrl => _directBase;

  String get _loginPageUrl => '$_directOrigin$_directLoginPath';

  String get academicServiceUrl => buildPortalUrl(
    '/xtgl/index_initMenu.html',
    queryParameters: {'jsdm': 'xs'},
  );

  static const directAcademicServiceUrl =
      'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs';

  String buildPortalUrl(
    String path, {
    ZhengfangMode mode = ZhengfangMode.direct,
    Map<String, dynamic>? queryParameters,
  }) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse(CasRoute(mode).url('$_directBase$normalizedPath'));
    if (queryParameters == null || queryParameters.isEmpty) {
      return uri.toString();
    }
    return uri
        .replace(
          queryParameters: queryParameters.map(
            (key, value) => MapEntry(key, value.toString()),
          ),
        )
        .toString();
  }

  String resolvePortalUrl(String urlOrPath) {
    final raw = urlOrPath.trim();
    if (raw.isEmpty) return raw;

    final uri = Uri.tryParse(raw);
    if (uri == null) return buildPortalUrl(raw);
    if (!uri.hasScheme) {
      return buildPortalUrl(uri.path, queryParameters: uri.queryParameters);
    }
    if (uri.scheme.toLowerCase() == 'http' &&
        uri.host.toLowerCase() == 'jwzx.zjxu.edu.cn') {
      return uri.replace(scheme: 'https', port: null).toString();
    }
    return raw;
  }

  // ── RSA encryption ──────────────────────────────────────────────────────────

  String _encryptPassword(
    String password,
    String modulusB64,
    String exponentB64,
  ) {
    BigInt decodeBigInt(String b64) {
      final bytes = base64.decode(b64);
      return bytes.fold(BigInt.zero, (acc, b) => (acc << 8) | BigInt.from(b));
    }

    final modulus = decodeBigInt(modulusB64);
    final exponent = decodeBigInt(exponentB64);
    final publicKey = RSAPublicKey(modulus, exponent);

    final cipher = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(publicKey));

    final input = Uint8List.fromList(utf8.encode(password));
    final encrypted = cipher.process(input);
    return base64.encode(encrypted);
  }

  // ── Image validation ─────────────────────────────────────────────────────────

  static bool _isValidImage(Uint8List data) {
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

  // Remaining ZhengfangAuth members are split into part files to keep source files under 1000 lines.
}
