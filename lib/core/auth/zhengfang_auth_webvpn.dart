part of 'zhengfang_auth.dart';

/// 受信教务入口业务会话探测结果（fail closed）。
enum AcademicEntrySessionStatus {
  /// 有可证明的教务业务成功证据（直连受信 origin 上的已认证教务页面）。
  authenticated,

  /// 明确落在教务（正方）登录入口 / 验证码页，需要教务登录。
  academicLoginRequired,

  /// 明确落在统一认证 CAS 登录入口，需要统一认证登录。
  unifiedLoginRequired,

  /// 无法证明（未知状态 / 网络异常 / 跨域或不可识别的跳转 / 无成功签名的 200）。
  unknown,
  connectionFailed,
  unknownRedirect,
  schoolBackendError,
}

/// 严格模式同步 Cookie 失败（仅教务 H5 入口准备使用）。
///
/// 抛出本异常即表示调用方**不得**据此判定入口 Ready。
class AcademicCookieSyncException implements Exception {
  const AcademicCookieSyncException(this.message);

  final String message;

  @override
  String toString() => 'AcademicCookieSyncException: $message';
}

bool _isAuthenticatedAcademicLocation(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final expectedHost = Uri.parse(ZhengfangAuth._directOrigin).host;
  if (uri.host.toLowerCase() != expectedHost.toLowerCase()) return false;
  return isZhengfangAuthenticatedUrl(url);
}

/// 200 响应体是否带正向的教务已认证页面签名。
///
/// 与 [ZhengfangAuth.isLoginSuccess] 对 200 响应的成功签名保持一致，不新增
/// 任何未经验证的标记；无法证明时调用方必须按 unknown 处理。
bool looksLikeAuthenticatedAcademicHtml(String html) {
  final lower = html.toLowerCase();
  if (lower.isEmpty) return false;
  if (lower.contains('/xtgl/index_initmenu.html') ||
      lower.contains('/xtgl/index_cxyhxxindex.html')) {
    return true;
  }
  return lower.contains('sessionuserkey') &&
      (lower.contains('/kbcx/xskbcx_cxxskbcxindex.html') ||
          lower.contains('/xsxxxggl/xsgrxxwh_cxxsgrxx.html'));
}

/// 受信教务入口响应的**纯函数**分类（fail closed，无网络、无副作用）。
@visibleForTesting
AcademicEntrySessionStatus classifyAcademicEntryResponse({
  ZhengfangMode mode = ZhengfangMode.direct,
  required Uri requestUri,
  required int status,
  required String location,
  required String html,
}) {
  final redirect = Uri.tryParse(location);
  if (redirect == null) return AcademicEntrySessionStatus.unknown;
  final resolvedLocation = requestUri.resolveUri(redirect).toString();

  switch (classifyLoginExchange(
    realUrl: resolvedLocation,
    html: status == 200 ? html : null,
  )) {
    case LoginPageKind.unifiedAuth || LoginPageKind.webVpnGateway:
      return AcademicEntrySessionStatus.unifiedLoginRequired;
    case LoginPageKind.zhengfang:
      return AcademicEntrySessionStatus.academicLoginRequired;
    case null:
      break;
  }

  if (status == 302 || status == 303) {
    if (_isAuthenticatedAcademicLocation(resolvedLocation)) {
      return AcademicEntrySessionStatus.authenticated;
    }
    return AcademicEntrySessionStatus.unknown;
  }
  if (status == 200) {
    if (looksLikeAuthenticatedAcademicHtml(html)) {
      return AcademicEntrySessionStatus.authenticated;
    }
    return AcademicEntrySessionStatus.unknown;
  }
  // 401 属于未认证；403 属于权限/业务拒绝，不判会话失效。
  if (status == 401) {
    return AcademicEntrySessionStatus.academicLoginRequired;
  }
  if (status == 403) {
    return AcademicEntrySessionStatus.unknown;
  }
  return AcademicEntrySessionStatus.unknown;
}

final _cookieNameForLog = RegExp(r"^\s*([!#$%&'*+\-.^_`|~0-9A-Za-z]+)=");
final _setCookieBoundaryForLog = RegExp(r',(?=\s*[^;,\s=]+=)');

void _logAcademicSessionProbe({
  required String caller,
  required String reason,
  required String outcome,
  Response<dynamic>? response,
  RequestOptions? request,
  LogLevel level = LogLevel.warn,
}) {
  final sent = (response?.requestOptions ?? request)
      ?.headers[io.HttpHeaders.cookieHeader];
  final cookieHeader = sent is String ? sent : '';
  List<String> names(Iterable<String> fields) => [
    for (final field in fields)
      if (_cookieNameForLog.firstMatch(field)?.group(1) case final String name)
        name,
  ];
  final requestNames = names(cookieHeader.split(';'));
  final fingerprint = sha256
      .convert(utf8.encode(cookieHeader))
      .toString()
      .substring(0, 8);
  final setCookieNames = names(
    (response?.headers[io.HttpHeaders.setCookieHeader] ?? const <String>[])
        .expand((value) => value.split(_setCookieBoundaryForLog)),
  );
  final location =
      response?.headers[io.HttpHeaders.locationHeader]?.firstOrNull ?? '';
  AppLogger.instance.auth(
    level,
    '教务会话校验 caller=$caller outcome=$outcome reason=$reason '
    'statusCode=${response?.statusCode ?? '-'} locationPath=${_locationPathForLog(location)} '
    'cookieNames=$requestNames cookieCount=${requestNames.length} '
    'cookieFingerprint=$fingerprint setCookieNames=$setCookieNames',
  );
}

/// 只保留公开的入口路径段。URL 可能把票据放在 query、路径参数或普通路径段。
String _locationPathForLog(String location) {
  final path = Uri.tryParse(location)?.path ?? '';
  if (path.isEmpty) return '-';
  final pathParameters = RegExp(
    r';|%3B',
    caseSensitive: false,
  ).firstMatch(path);
  final clean = path.substring(0, pathParameters?.start ?? path.length);
  const publicSegments = {
    '',
    'cas',
    'casclient',
    'jw',
    'jwglxt',
    'xtgl',
    'login',
    'zfssologin',
    'kaptcha',
    'login_slogin.html',
    'login_logoutaccount.html',
    'index_initmenu.html',
    'index_cxyhxxindex.html',
    'index',
  };
  return clean
      .split('/')
      .map((segment) {
        return publicSegments.contains(segment.toLowerCase())
            ? segment
            : '[redacted]';
      })
      .join('/');
}

extension ZhengfangAuthSessionExtension on ZhengfangAuth {
  /// 同步直连教务系统 Cookie 到 WebView。
  Future<void> syncDirectCookiesToWebView() async {
    await syncCookiesToWebViewForMode(ZhengfangMode.direct);
  }

  /// 同步直连教务 Cookie 到 WebView；绝不跨库复制 CAS `unifiedAuth` Cookie。
  Future<void> syncCookiesToWebViewForMode(
    ZhengfangMode mode, {
    bool Function()? isIdentityCurrent,
    bool strict = false,
  }) async {
    await DioClient.instance.ensureInitialized();

    final cookieManager = CookieManager.instance();
    final cookieJar = _cookieJar;
    final uris = [
      Uri.parse('${ZhengfangAuth._directOrigin}/'),
      Uri.parse(
        '${ZhengfangAuth._directOrigin}${ZhengfangAuth._directLoginPath}',
      ),
      Uri.parse('${ZhengfangAuth._directBase}/'),
      Uri.parse(
        '${ZhengfangAuth._directOrigin}/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
      ),
    ];

    var loadedAnyCookie = false;

    for (final uri in uris) {
      if (isIdentityCurrent != null && !isIdentityCurrent()) {
        if (strict) {
          throw const AcademicCookieSyncException('Cookie 同步期间身份已变化');
        }
        return;
      }
      try {
        final cookies = await cookieJar.loadForRequest(uri);
        if (cookies.isNotEmpty) loadedAnyCookie = true;
        if (isIdentityCurrent != null && !isIdentityCurrent()) {
          if (strict) {
            throw const AcademicCookieSyncException('Cookie 同步期间身份已变化');
          }
          return;
        }
        await _clearWebViewCookiesForUri(
          cookieManager,
          uri,
          cookies,
          isIdentityCurrent: isIdentityCurrent,
          strict: strict,
        );
        for (final cookie in cookies) {
          if (isIdentityCurrent != null && !isIdentityCurrent()) {
            if (strict) {
              throw const AcademicCookieSyncException('Cookie 同步期间身份已变化');
            }
            return;
          }
          final domain = (cookie.domain ?? '').trim();
          await cookieManager.setCookie(
            url: WebUri('${uri.scheme}://${uri.host}/'),
            name: cookie.name,
            value: cookie.value,
            domain: domain.isNotEmpty ? domain : uri.host,
            path: (cookie.path ?? '').trim().isNotEmpty
                ? cookie.path!.trim()
                : '/',
            isSecure: cookie.secure,
            isHttpOnly: cookie.httpOnly,
            expiresDate: cookie.expires?.millisecondsSinceEpoch,
          );
        }

        final syncedCookies = await cookieManager.getCookies(
          url: WebUri('${uri.scheme}://${uri.host}${uri.path}'),
        );
        if (isIdentityCurrent != null && !isIdentityCurrent()) {
          if (strict) {
            throw const AcademicCookieSyncException('Cookie 同步期间身份已变化');
          }
          return;
        }
        final expectedValues = {
          for (final cookie in cookies) cookie.name: cookie.value,
        };
        final syncedValues = {
          for (final cookie in syncedCookies) cookie.name: cookie.value,
        };
        final mismatchCount = expectedValues.entries
            .where((entry) => syncedValues[entry.key] != entry.value)
            .length;
        if (mismatchCount > 0) {
          if (strict) {
            throw AcademicCookieSyncException(
              '教务 Cookie 同步校验不完整: ${uri.host}${uri.path} '
              '($mismatchCount 项未更新)',
            );
          }
          AppLogger.instance.auth(
            LogLevel.warn,
            '教务 Cookie 同步不完整: ${uri.host}${uri.path} '
            '($mismatchCount 项未更新)',
          );
        }
      } on AcademicCookieSyncException {
        rethrow;
      } catch (e) {
        if (strict) {
          throw AcademicCookieSyncException(
            '同步教务 Cookie 失败: ${uri.host}${uri.path}',
          );
        }
        AppLogger.instance.auth(LogLevel.error, '同步教务 Cookie 失败: $e');
      }
    }

    if (strict && !loadedAnyCookie) {
      throw const AcademicCookieSyncException('已认证会话未读到任何可同步的教务 Cookie');
    }
  }

  /// 探测受信教务入口的直连业务会话（fail closed）。
  Future<AcademicEntrySessionStatus> probeTrustedEntrySession({
    ZhengfangMode mode = ZhengfangMode.direct,
    required String requestUrl,
    CancelToken? cancelToken,
  }) async {
    await DioClient.instance.ensureInitialized();
    final requestUri = Uri.tryParse(requestUrl);
    if (requestUri == null) return AcademicEntrySessionStatus.unknown;

    try {
      final response = await _sendWithProxyFallback<String>(
        label: '教务受信入口会话探测',
        cancelToken: cancelToken,
        request: (dio, token) => dio.get<String>(
          requestUrl,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': _loginPageUrl},
          ),
        ),
      );

      final status = response.statusCode ?? 0;
      final location = response.headers.value('location') ?? '';
      final classified = classifyAcademicEntryResponse(
        requestUri: requestUri,
        status: status,
        location: location,
        html: response.data ?? '',
      );
      if (classified != AcademicEntrySessionStatus.unknown) return classified;
      if (status >= 500 && status < 600) {
        return AcademicEntrySessionStatus.schoolBackendError;
      }
      if (status >= 300 &&
          status < 400 &&
          status != 304 &&
          location.isNotEmpty) {
        final parsed = Uri.tryParse(location.trim());
        if (parsed != null) {
          final target = requestUri.resolveUri(parsed);
          if (target.host.toLowerCase() != requestUri.host.toLowerCase()) {
            return AcademicEntrySessionStatus.unknownRedirect;
          }
        }
      }
      return classified;
    } on DioException catch (error) {
      AppLogger.instance.auth(
        LogLevel.warn,
        '教务受信入口会话探测失败（网络异常）: ${error.type} ${error.message}',
      );
      return isRouteConnectionFailure(error)
          ? AcademicEntrySessionStatus.connectionFailed
          : AcademicEntrySessionStatus.unknown;
    } catch (error) {
      AppLogger.instance.auth(LogLevel.warn, '教务受信入口会话探测失败（未知异常）: $error');
      return AcademicEntrySessionStatus.unknown;
    }
  }

  Future<Map<String, String>> buildWebViewHeaders(String targetUrl) async {
    await DioClient.instance.ensureInitialized();
    final resolvedUrl = resolvePortalUrl(targetUrl);
    final uri = Uri.parse(resolvedUrl);
    final cookies = await _cookieJar.loadForRequest(uri);
    final cookieHeader = cookies
        .map((cookie) => '${cookie.name}=${cookie.value}')
        .join('; ');

    return {
      if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
      'Referer': _loginPageUrl,
    };
  }

  Future<Map<String, String>> buildWebViewHeadersForMode({
    ZhengfangMode mode = ZhengfangMode.direct,
    required String resolvedUrl,
  }) => buildWebViewHeaders(resolvedUrl);

  /// 同步直连 Cookie 到 WebView。
  Future<void> syncCookiesToWebView() => syncDirectCookiesToWebView();

  /// 校验直连教务会话是否仍然有效。
  Future<bool?> validateSession({
    bool revokeOnInvalid = true,
    ZhengfangMode? mode,
    String caller = 'unspecified',
    CancelToken? cancelToken,
  }) async {
    if (!_sessionActive) return false;

    final revisionAtStart = _sessionRevision;
    final accountAtStart = currentStudentId;
    final epochAtStart = revokeOnInvalid
        ? await durableAcademicEpochOrUnknown()
        : -1;

    await DioClient.instance.ensureInitialized();
    final indexUrl = '$_baseUrl/xtgl/index_initMenu.html';

    try {
      final response = await _sendWithProxyFallback<String>(
        label: '教务会话校验',
        cancelToken: cancelToken,
        request: (dio, token) => dio.get<String>(
          indexUrl,
          queryParameters: {'jsdm': 'xs'},
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 1000,
            headers: {'Referer': _loginPageUrl},
          ),
        ),
      );

      final statusCode = response.statusCode ?? 0;
      final location = response.headers.value('location') ?? '';
      final html = (response.data ?? '').toLowerCase();

      // 只有明确的教务登录入口/登录页才判教务会话失效；CAS 跳转或网络异常不撤销。
      final resolvedLocation = location.isEmpty
          ? ''
          : Uri.parse(indexUrl).resolve(location).toString();
      final redirectedToLogin =
          (statusCode == 302 || statusCode == 303) &&
          classifyLoginUrl(
                resolvedLocation,
                kinds: const {LoginPageKind.zhengfang},
              ) !=
              null;
      final loginPageReturned =
          statusCode == 200 && looksLikeZhengfangLoginHtml(html);

      final failure = switch (statusCode) {
        302 || 303 when redirectedToLogin => 'redirected',
        200 when loginPageReturned => 'loginHtml',
        901 => 'status901',
        401 => 'status401',
        _ => null,
      };
      if (failure != null) {
        final stale = _sessionRevision != revisionAtStart;
        _logAcademicSessionProbe(
          caller: caller,
          reason: failure,
          outcome: stale
              ? 'stale'
              : (revokeOnInvalid ? 'revoke_if_current' : 'invalid'),
          response: response,
        );
        if (stale) return null;
        if (!revokeOnInvalid) {
          return false;
        }
        await revokeExpiredSessionIfCurrent(
          revision: revisionAtStart,
          account: accountAtStart,
          expectedEpoch: epochAtStart,
        );
        return false;
      }

      if (_sessionRevision != revisionAtStart) return null;
      if (statusCode == 200 && looksLikeAuthenticatedAcademicHtml(html)) {
        return true;
      }
      if ((statusCode == 302 || statusCode == 303) &&
          _isAuthenticatedAcademicLocation(
            Uri.parse(indexUrl).resolve(location).toString(),
          )) {
        return true;
      }
      return null;
    } on DioException catch (e) {
      _logAcademicSessionProbe(
        caller: caller,
        reason: e.type.name,
        outcome: 'networkError',
        response: e.response,
        request: e.requestOptions,
      );
      return null;
    } catch (_) {
      _logAcademicSessionProbe(
        caller: caller,
        reason: 'exception',
        outcome: 'unknown',
      );
      return null;
    }
  }
}
