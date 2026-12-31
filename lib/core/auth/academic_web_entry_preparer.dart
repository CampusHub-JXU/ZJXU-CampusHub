import 'dart:async';

import 'package:dio/dio.dart';

import '../logging/app_logger.dart';
import '../network/campus_network_controller.dart';
import '../network/dio_client.dart';
import '../network/route_failure.dart';
import 'academic_cas_sso_adapter.dart';
import 'academic_evaluation.dart';
import 'academic_request_identity.dart';
import 'cas_routed_access.dart';
import 'auth_failure.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

/// 教务 H5 入口的准备结果（headless，不展示任何 UI）。
sealed class AcademicWebEntryResult {
  const AcademicWebEntryResult();
}

/// 已准备就绪：可直接交给 WebView 载入 [url]，并携带 [headers]。
class AcademicWebEntryReady extends AcademicWebEntryResult {
  AcademicWebEntryReady({
    required this.url,
    required Map<String, String> headers,
    this.selectedMode = ZhengfangMode.direct,
  }) : headers = Map<String, String>.unmodifiable(headers);

  final String url;
  final Map<String, String> headers;
  final ZhengfangMode selectedMode;

  @override
  String toString() =>
      'AcademicWebEntryReady(mode=$selectedMode, url=$url, '
      '${headers.length} header(s))';
}

/// 教务会话有效，但学校要求先完成学生评教，需要先打开评教页面。
class AcademicWebEntryNeedsEvaluation extends AcademicWebEntryResult {
  AcademicWebEntryNeedsEvaluation({
    required this.url,
    required Map<String, String> headers,
    this.selectedMode = ZhengfangMode.direct,
  }) : headers = Map<String, String>.unmodifiable(headers);

  final String url;
  final Map<String, String> headers;
  final ZhengfangMode selectedMode;

  @override
  String toString() =>
      'AcademicWebEntryNeedsEvaluation(mode=$selectedMode, url=$url, '
      '${headers.length} header(s))';
}

/// 教务账号会话不可用，需要用户完成登录。
class AcademicWebEntryNeedsAcademicLogin extends AcademicWebEntryResult {
  const AcademicWebEntryNeedsAcademicLogin();

  @override
  String toString() => 'AcademicWebEntryNeedsAcademicLogin()';
}

/// 统一认证（CAS）会话过期，需要用户先完成统一认证登录。
class AcademicWebEntryNeedsUnifiedLogin extends AcademicWebEntryResult {
  const AcademicWebEntryNeedsUnifiedLogin();

  @override
  String toString() => 'AcademicWebEntryNeedsUnifiedLogin()';
}

/// 暂时不可用（网络未知 / 初始化失败 / 服务端异常），不代表会话失效。
class AcademicWebEntryUnavailable extends AcademicWebEntryResult {
  const AcademicWebEntryUnavailable(this.message);

  final String message;

  @override
  String toString() => 'AcademicWebEntryUnavailable($message)';
}

/// 目标被拒绝：非受信入口 / 携带 ticket / 越权 query，一律 fail closed。
class AcademicWebEntryDenied extends AcademicWebEntryResult {
  const AcademicWebEntryDenied(this.message);

  final String message;

  @override
  String toString() => 'AcademicWebEntryDenied($message)';
}

/// 本次准备已作废：被调用方取消、超出预算或准备期间身份/网络已变化。
enum AcademicWebEntryStaleReason {
  /// 调用方取消或整体预算耗尽，传输已被真实取消。
  cancelled,

  /// 准备期间账号 / auth revision 变化，旧 owner 的结果必须丢弃。
  identityChanged,

  /// 准备期间物理网络世代变化，需要重新按新网络准备。
  networkChanged,
}

class AcademicWebEntryStale extends AcademicWebEntryResult {
  const AcademicWebEntryStale(this.reason);

  final AcademicWebEntryStaleReason reason;

  @override
  String toString() => 'AcademicWebEntryStale($reason)';
}

/// 教务业务会话探测器：返回 fail-closed 的分类结果
/// （[AcademicEntrySessionStatus]）；无法证明时必须返回 `unknown`，绝不判就绪。
typedef AcademicSessionProber = Future<AcademicEntrySessionStatus> Function(
  ZhengfangMode mode,
  String requestUrl,
  CancelToken token,
);

/// 同步直连教务 Cookie 到 WebView；[isIdentityCurrent] 会在每个写副作用前复核。
typedef AcademicCookieSyncer = Future<void> Function(
  ZhengfangMode mode,
  bool Function() isIdentityCurrent,
);

/// 构造 WebView 初始请求头。
typedef AcademicHeaderBuilder = Future<Map<String, String>> Function(
  ZhengfangMode mode,
  String resolvedUrl,
);

/// 通过已登录 CAS 会话静默建立/刷新教务会话。
typedef AcademicCasSsoEstablisher = Future<AcademicCasSsoResult> Function(
  CancelToken token,
);

/// 从固定的教务 H5 入口准备业务会话，并为实际选中的路由同步 Cookie。
class AcademicWebEntryPreparer {
  AcademicWebEntryPreparer({
    AcademicSessionProber? academicSessionProber,
    AcademicCookieSyncer? cookieSyncer,
    AcademicHeaderBuilder? headerBuilder,
    AcademicCasSsoEstablisher? casSsoEstablisher,
    AcademicCasSsoEstablisher? webVpnSsoEstablisher,
  }) : _academicSessionProber =
           academicSessionProber ?? _defaultAcademicSessionProber,
       _cookieSyncer = cookieSyncer ?? _defaultCookieSyncer,
       _headerBuilder = headerBuilder ?? _defaultHeaderBuilder,
       _casSsoEstablisher = casSsoEstablisher ?? _defaultCasSsoEstablisher,
       _webVpnSsoEstablisher = webVpnSsoEstablisher ?? _establishWebVpn;

  static final AcademicWebEntryPreparer instance = AcademicWebEntryPreparer();

  static const String trustedOrigin = 'https://jwzx.zjxu.edu.cn';
  static const String trustedEntryPath = '/jwglxt/xtgl/index_initMenu.html';
  static const Set<String> trustedJsdmValues = {'xs', 'query'};
  static const Duration defaultTotalBudget = Duration(seconds: 20);

  final AcademicSessionProber _academicSessionProber;
  final AcademicCookieSyncer _cookieSyncer;
  final AcademicHeaderBuilder _headerBuilder;
  final AcademicCasSsoEstablisher _casSsoEstablisher;
  final AcademicCasSsoEstablisher _webVpnSsoEstablisher;

  static Future<AcademicCasSsoResult> _establishWebVpn(
    CancelToken token,
  ) async {
    final identity = currentAcademicIdentity;
    final session = await captureAcademicSession(identity);
    if (currentAcademicIdentity != identity ||
        (identity.owner != null && session == null)) {
      return const AcademicCasSsoFailure(
        '教务身份已变化',
        kind: AuthFailureKind.staleOperation,
      );
    }
    return AcademicCasSsoAdapter.instance.establishAcademicSession(
      useWebVpn: true,
      expectedAcademicSession: session,
      cancelToken: token,
      syncWebViewCookies: false,
    );
  }

  /// 构造受信入口 URL；`jsdm` 不在白名单时返回 null。
  static String? trustedEntryUrl({String jsdm = 'xs'}) {
    final normalized = jsdm.trim().toLowerCase();
    if (!trustedJsdmValues.contains(normalized)) return null;
    return Uri.https('jwzx.zjxu.edu.cn', trustedEntryPath, {
      'jsdm': normalized,
    }).toString();
  }

  /// 严格校验是否为受信入口：https + 精确 origin + 精确 path + 仅 `jsdm`
  /// 且值在白名单、无 userInfo / fragment / ticket / 其它 query。
  static bool isTrustedEntryUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.host.toLowerCase() != 'jwzx.zjxu.edu.cn') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443) return false;
    if (uri.path != trustedEntryPath) return false;
    if (uri.hasFragment) return false;

    final params = uri.queryParametersAll;
    if (params.length != 1) return false;
    final jsdm = params['jsdm'];
    if (jsdm == null || jsdm.length != 1) return false;
    return trustedJsdmValues.contains(jsdm.first.trim().toLowerCase());
  }

  /// 准备受信教务入口（直连 `jwzx.zjxu.edu.cn`，必要时优先通过 CAS 静默建立会话）。
  Future<AcademicWebEntryResult> prepare({
    bool useWebVpn = false,
    String jsdm = 'xs',
    CancelToken? cancelToken,
    Duration totalBudget = defaultTotalBudget,
  }) async {
    final targetUrl = trustedEntryUrl(jsdm: jsdm);
    if (targetUrl == null) {
      return const AcademicWebEntryDenied('非受信教务入口');
    }

    final budget = _EntryBudget(cancelToken ?? CancelToken(), totalBudget);
    try {
      return await _prepare(
        targetUrl: targetUrl,
        budget: budget,
        useWebVpn: useWebVpn,
      );
    } finally {
      budget.dispose();
    }
  }

  Future<AcademicWebEntryResult> _prepare({
    required bool useWebVpn,
    required String targetUrl,
    required _EntryBudget budget,
  }) async {
    final zhengfang = ZhengfangAuth.instance;
    final unified = UnifiedAuthService.instance;

    var zfRevision = zhengfang.sessionRevision;
    var zfAccount = zhengfang.currentStudentId?.trim() ?? '';
    final uaRevision = unified.sessionRevision;
    final uaAccount = unified.currentAccount?.trim() ?? '';
    final networkGenAtStart = CampusNetworkController.instance.generation;

    bool casCurrent() =>
        unified.sessionRevision == uaRevision &&
        (unified.currentAccount?.trim() ?? '') == uaAccount;

    bool identityCurrent() {
      final zfCurrent =
          zhengfang.sessionRevision == zfRevision &&
          (zhengfang.currentStudentId?.trim() ?? '') == zfAccount;
      return zfCurrent && casCurrent();
    }

    bool networkCurrent() =>
        CampusNetworkController.instance.generation == networkGenAtStart;

    AcademicWebEntryResult? afterAwait({bool allowAcademicUpdate = false}) {
      if (!(allowAcademicUpdate ? casCurrent() : identityCurrent())) {
        budget.cancel('identity changed during academic entry preparation');
        return const AcademicWebEntryStale(
          AcademicWebEntryStaleReason.identityChanged,
        );
      }
      if (!networkCurrent()) {
        budget.cancel('network changed during academic entry preparation');
        return const AcademicWebEntryStale(
          AcademicWebEntryStaleReason.networkChanged,
        );
      }
      if (budget.exhausted) {
        return const AcademicWebEntryStale(
          AcademicWebEntryStaleReason.cancelled,
        );
      }
      return null;
    }

    try {
      await DioClient.instance.ensureInitialized();
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务 H5 入口准备：网络层初始化失败',
        error: error,
        stackTrace: stackTrace,
      );
      return const AcademicWebEntryUnavailable('网络层初始化失败');
    }
    final initGuard = afterAwait();
    if (initGuard != null) return initGuard;

    var attemptedCasSso = false;
    var mode = useWebVpn ? ZhengfangMode.webVpn : ZhengfangMode.direct;
    if (useWebVpn && !unified.isLoggedIn) {
      return const AcademicWebEntryNeedsUnifiedLogin();
    }

    Future<AcademicWebEntryResult?> tryCasSso() async {
      attemptedCasSso = true;
      final establish = mode == ZhengfangMode.webVpn
          ? _webVpnSsoEstablisher
          : _casSsoEstablisher;
      final sso = await establish(budget.token);
      final guard = afterAwait(allowAcademicUpdate: true);
      if (guard != null) return guard;
      switch (sso) {
        case AcademicCasSsoSuccess(:final studentId, :final selectedMode):
          mode = selectedMode;
          zfRevision = zhengfang.sessionRevision;
          zfAccount = zhengfang.currentStudentId?.trim() ?? '';
          if (zfAccount != studentId) {
            return const AcademicWebEntryStale(
              AcademicWebEntryStaleReason.identityChanged,
            );
          }
          return null;
        case AcademicCasSsoFailure(:final kind, :final message):
          if (kind == AuthFailureKind.casSessionExpired) {
            return const AcademicWebEntryNeedsUnifiedLogin();
          }
          return AcademicWebEntryUnavailable(message);
      }
    }

    if (!zhengfang.isLoggedIn || useWebVpn) {
      if (unified.isLoggedIn) {
        final ssoResult = await tryCasSso();
        if (ssoResult != null) return ssoResult;
      } else {
        return const AcademicWebEntryNeedsAcademicLogin();
      }
    }

    Future<AcademicEntrySessionStatus> probeSelected() => _probe(
      mode: mode,
      requestUrl: CasRoute(mode).url(targetUrl),
      budget: budget,
    );
    var probe = await probeSelected();
    final probeGuard = afterAwait();
    if (probeGuard != null) return probeGuard;

    if (probe == AcademicEntrySessionStatus.academicLoginRequired &&
        !attemptedCasSso &&
        unified.isLoggedIn) {
      final ssoResult = await tryCasSso();
      if (ssoResult != null) return ssoResult;
      probe = await probeSelected();
      final secondProbeGuard = afterAwait();
      if (secondProbeGuard != null) return secondProbeGuard;
    }

    if (probe == AcademicEntrySessionStatus.webVpnRequired &&
        mode == ZhengfangMode.direct) {
      if (!unified.isLoggedIn) return const AcademicWebEntryNeedsUnifiedLogin();
      mode = ZhengfangMode.webVpn;
      final ssoResult = await tryCasSso();
      if (ssoResult != null) return ssoResult;
      probe = await probeSelected();
      final guard = afterAwait();
      if (guard != null) return guard;
    }
    final evaluationRequired =
        probe == AcademicEntrySessionStatus.studentEvaluationRequired;
    final resolvedUrl = CasRoute(mode)
        .url(evaluationRequired ? AcademicEvaluation.defaultUrl : targetUrl);
    if (evaluationRequired) {
      ZhengfangAuth.instance.markStudentEvaluationRequired(url: resolvedUrl);
    } else {
      final probeResult = _interpretProbe(probe);
      if (probeResult != null) return probeResult;
    }

    try {
      await _cookieSyncer(
        mode,
        () => identityCurrent() && networkCurrent() && !budget.exhausted,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务 H5 入口准备：Cookie 同步失败',
        error: error,
        stackTrace: stackTrace,
      );
      final cookieGuard = afterAwait();
      if (cookieGuard != null) return cookieGuard;
      return const AcademicWebEntryUnavailable('Cookie 同步失败');
    }
    final cookieGuard = afterAwait();
    if (cookieGuard != null) return cookieGuard;

    final Map<String, String> headers;
    try {
      headers = await _headerBuilder(mode, resolvedUrl);
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务 H5 入口准备：请求头构造失败',
        error: error,
        stackTrace: stackTrace,
      );
      final headerGuard = afterAwait();
      if (headerGuard != null) return headerGuard;
      return const AcademicWebEntryUnavailable('请求头构造失败');
    }
    final headerGuard = afterAwait();
    if (headerGuard != null) return headerGuard;

    AppLogger.instance.auth(
      LogLevel.info,
      evaluationRequired
          ? '教务 H5 入口被强制学生评教拦截 [${mode.name}]'
          : '教务 H5 入口就绪 [${mode.name}]',
    );
    if (evaluationRequired) {
      return AcademicWebEntryNeedsEvaluation(
        url: resolvedUrl,
        headers: headers,
        selectedMode: mode,
      );
    }
    ZhengfangAuth.instance.clearStudentEvaluationRequired();
    return AcademicWebEntryReady(
      url: resolvedUrl,
      headers: headers,
      selectedMode: mode,
    );
  }

  AcademicWebEntryResult? _interpretProbe(AcademicEntrySessionStatus probe) {
    switch (probe) {
      case AcademicEntrySessionStatus.authenticated:
        return null;
      case AcademicEntrySessionStatus.academicLoginRequired:
        return const AcademicWebEntryNeedsAcademicLogin();
      case AcademicEntrySessionStatus.unifiedLoginRequired:
        return const AcademicWebEntryNeedsUnifiedLogin();
      case AcademicEntrySessionStatus.studentEvaluationRequired:
        return null;
      case AcademicEntrySessionStatus.unknown:
      case AcademicEntrySessionStatus.webVpnRequired:
        return const AcademicWebEntryUnavailable('无法确认教务会话状态');
      case AcademicEntrySessionStatus.connectionFailed:
        return AcademicWebEntryUnavailable(
          RouteFailureReason.connectionFailed.message,
        );
      case AcademicEntrySessionStatus.unknownRedirect:
        return AcademicWebEntryUnavailable(
          RouteFailureReason.unknownRedirect.message,
        );
      case AcademicEntrySessionStatus.schoolBackendError:
        return AcademicWebEntryUnavailable(
          RouteFailureReason.schoolBackendError.message,
        );
    }
  }

  Future<AcademicEntrySessionStatus> _probe({
    required ZhengfangMode mode,
    required String requestUrl,
    required _EntryBudget budget,
  }) async {
    try {
      return await _academicSessionProber(mode, requestUrl, budget.token);
    } catch (error, stackTrace) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务 H5 入口准备：业务会话探测异常',
        error: error,
        stackTrace: stackTrace,
      );
      return AcademicEntrySessionStatus.unknown;
    }
  }

  static Future<AcademicCasSsoResult> _defaultCasSsoEstablisher(
    CancelToken token,
  ) => ZhengfangAuth.instance.establishSessionViaCas(
    automatic: false,
    syncWebViewCookies: false,
    cancelToken: token,
  );

  static Future<AcademicEntrySessionStatus> _defaultAcademicSessionProber(
    ZhengfangMode mode,
    String requestUrl,
    CancelToken token,
  ) {
    return ZhengfangAuth.instance.probeTrustedEntrySession(
      mode: mode,
      requestUrl: requestUrl,
      cancelToken: token,
    );
  }

  static Future<void> _defaultCookieSyncer(
    ZhengfangMode mode,
    bool Function() isIdentityCurrent,
  ) {
    return ZhengfangAuth.instance.syncCookiesToWebViewForMode(
      mode,
      isIdentityCurrent: isIdentityCurrent,
      strict: true,
    );
  }

  static Future<Map<String, String>> _defaultHeaderBuilder(
    ZhengfangMode mode,
    String resolvedUrl,
  ) {
    return ZhengfangAuth.instance.buildWebViewHeadersForMode(
      mode: mode,
      resolvedUrl: resolvedUrl,
    );
  }
}

class _EntryBudget {
  _EntryBudget(this.token, this.totalBudget) {
    if (token.isCancelled) {
      _taken = true;
      return;
    }
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      _taken = true;
      token.cancel('academic entry budget exceeded');
      return;
    }
    _timer = Timer(remaining, () {
      _taken = true;
      if (!token.isCancelled) {
        token.cancel('academic entry budget exceeded');
      }
    });
  }

  final CancelToken token;
  final Duration totalBudget;
  final DateTime startedAt = DateTime.now();
  Timer? _timer;
  bool _taken = false;

  DateTime get deadline => startedAt.add(totalBudget);
  bool get taken => _taken || token.isCancelled;
  bool get exhausted => taken || DateTime.now().isAfter(deadline);

  void cancel(String reason) {
    _taken = true;
    if (!token.isCancelled) token.cancel(reason);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
