import 'dart:async';
import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../auth/cas_auth_broker.dart';
import '../auth/cas_routed_access.dart';
import '../auth/unified_auth.dart';
import '../auth/webview_cookie_bridge.dart';
import '../auth/webview_cookie_sync.dart';
import '../auth/zhengfang_auth.dart';
import '../logging/app_logger.dart';
import 'dio_client.dart';
import 'network_settings.dart';
import 'proxy_mode.dart';
import 'route_failure.dart';
import 'route_gate.dart';

/// WebVPN 网关确保结果：ready 三态 + 本次选中的连接模式。
class WebVpnGatewayEnsureResult {
  const WebVpnGatewayEnsureResult({
    required this.ready,
    this.selectedMode,
    this.failure,
    this.rateLimit,
  });

  final bool? ready;
  final ZhengfangMode? selectedMode;
  final RouteFailure? failure;
  final AuthRateLimitException? rateLimit;
}

/// 校外内网业务的最小化 WebVPN 兼容模块。
///
/// 教务系统（`jwzx.zjxu.edu.cn`）已退出 WebVPN 默认路径与回退链路；
/// 本模块仅服务仍依赖校内网关代理的非教务业务（如实践教学 `sjjx`、体测
/// `jkjy`、移动大厅 `mobilehall`、图书馆 `libapp`、旧版一卡通 `ecard:8012`、
/// 校务服务等），并共用全局唯一 [RouteGate.instance]。
class WebVpnCompat {
  WebVpnCompat._();

  static final WebVpnCompat instance = WebVpnCompat._();

  static const String webVpnBase = 'https://webvpn.zjxu.edu.cn';
  static const String webVpnGatewayServiceUrl =
      'https://webvpn.zjxu.edu.cn/login?cas_login=true';
  static const String webVpnGatewayLoginUrl =
      'https://webvpn.zjxu.edu.cn/login';
  static const String _webVpnCasPath = '/login';

  static const Map<String, String> _webVpnHostPrefixes = <String, String>{
    'twdekt.zjxu.edu.cn':
        '77726476706e69737468656265737421e4e045992c24264a74109ce29d51367bc8e6',
    'libapp.zjxu.edu.cn':
        '77726476706e69737468656265737421fcfe439d3720264a74109ce29d51367b2b47',
    'zhx.zjxu.edu.cn':
        '77726476706e69737468656265737421eaff59d23d3a7045300d8db9d6562d',
    'sjjx.zjxu.edu.cn':
        '77726476706e69737468656265737421e3fd4b84692a62486b468ca88d1b203b',
    'jkjy.zjxu.edu.cn':
        '77726476706e69737468656265737421fafc4b85692a62486b468ca88d1b203b',
    'mobilehall.zjxu.edu.cn': '77726476706e69737468656265737421fdf843952b3560517204c7b6924d367bdd166b13aa07',
    'ecard.zjxu.edu.cn':
        '77726476706e69737468656265737421f5f4408e237e725a661dc7a99c406d363e',
  };

  bool _gatewaySessionActive = false;

  bool get isGatewayLoggedIn => _gatewaySessionActive;

  void markGatewayLoggedIn() {
    _gatewaySessionActive = true;
  }

  void markGatewayLoggedOut() {
    _gatewaySessionActive = false;
    RouteGate.instance.invalidateAll();
  }

  /// 将支持的内网 URL 重写为 WebVPN 代理 URL；未配置或已是代理 URL 原样返回。
  String buildProxyUrl(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return url;

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return url;
    }
    if (uri.host.toLowerCase() == 'webvpn.zjxu.edu.cn') {
      return url;
    }

    final protocol = uri.scheme.toLowerCase();
    final portSegment = uri.hasPort ? '-${uri.port}' : '';
    final encryptedHost = _webVpnHostPrefixes[uri.host.toLowerCase()];
    if (encryptedHost == null) {
      return url;
    }
    final query = uri.hasQuery ? '?${uri.query}' : '';
    final fragment = uri.hasFragment ? '#${uri.fragment}' : '';

    return '$webVpnBase/$protocol$portSegment/$encryptedHost${uri.path}$query$fragment';
  }

  /// 探测 WebVPN 网关可达性。
  Future<RouteFailureReason?> probeGatewayFailure() async {
    final token = CancelToken();
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
        followRedirects: false,
        validateStatus: (s) => s != null && s < 600,
      ),
    );
    applyProxyModeToDio(
      dio,
      ignoreSystemProxy: NetworkSettings.instance.ignoreSystemProxy.value,
    );
    try {
      final resp = await dio
          .get<String>(webVpnGatewayLoginUrl, cancelToken: token)
          .timeout(
            const Duration(seconds: 8),
            onTimeout: () {
              token.cancel('WebVPN reachability probe timed out');
              throw TimeoutException('WebVPN reachability probe timed out');
            },
          );
      final uri = resp.realUri;
      AppLogger.instance.auth(
        LogLevel.info,
        'WebVPN 连通性 status=${resp.statusCode} at ${uri.host}${uri.path}',
      );
      return (resp.statusCode ?? 0) < 400
          ? null
          : RouteFailureReason.webVpnGatewayFailed;
    } catch (e) {
      AppLogger.instance.auth(
        LogLevel.warn,
        'WebVPN 不可达 webvpn.zjxu.edu.cn: ${e is DioException ? e.type : e.runtimeType}',
      );
      return RouteFailureReason.connectionFailed;
    } finally {
      dio.close(force: true);
    }
  }

  /// 清理 WebVPN 网关 Cookie（不触碰 CAS `newca.zjxu.edu.cn` Cookie）。
  Future<void> clearGatewayCookies() async {
    try {
      await DioClient.instance.ensureInitialized();
      final jar = DioClient.instance.unifiedAuthCookieJar;
      final uris = [
        Uri.parse('$webVpnBase/'),
        Uri.parse('$webVpnBase$_webVpnCasPath'),
      ];
      for (final uri in uris) {
        final cookies = await jar.loadForRequest(uri);
        if (cookies.isEmpty) continue;
        await jar.delete(uri);
      }
      final host = Uri.parse(webVpnBase).host;
      final expired = <io.Cookie>[];
      for (final domain in [host, '.$host']) {
        final paths = jar.domainCookies[domain];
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
      if (expired.isNotEmpty) {
        await jar.saveFromResponse(Uri.parse('$webVpnBase/'), expired);
      }
    } catch (_) {}
  }

  Future<void> invalidateSession() async {
    markGatewayLoggedOut();
    await clearGatewayCookies();
  }

  /// 确保非教务目标 URL 的访问路由与（WebVPN 时）网关会话；绝不修改全局 [ZhengfangAuth.mode]。
  Future<WebVpnGatewayEnsureResult> ensureGatewaySessionResult({
    bool syncWebViewCookies = true,
    required String targetUrl,
    bool forceWebVpn = false,
    bool allowReverseFallback = true,
    CancelToken? cancelToken,
  }) async {
    await DioClient.instance.ensureInitialized();
    final unified = UnifiedAuthService.instance;
    final unifiedRevision = unified.sessionRevision;
    bool identityCurrent() => unified.sessionRevision == unifiedRevision;
    final target = Uri.parse(targetUrl);
    try {
      final lease = await RouteGate.instance.acquire(
        target,
        scope: 'webvpn-compat',
        sessionRevision: unifiedRevision,
        preferredMode: forceWebVpn ? ZhengfangMode.webVpn : null,
        allowReverseFallback: allowReverseFallback,
        cancelToken: cancelToken,
        prepareWebVpn: (token, deadline) async {
          if (!identityCurrent() || !unified.isLoggedIn) {
            throw const CasAuthExpiredException();
          }
          await CasRoutedAccess.ensureGateway(token, deadline);
        },
      );
      if (!identityCurrent()) {
        return const WebVpnGatewayEnsureResult(ready: null);
      }
      if (lease.mode == ZhengfangMode.webVpn) {
        markGatewayLoggedIn();
        if (syncWebViewCookies) {
          await syncCookiesToWebView(
            resolvedUrl: buildProxyUrl(targetUrl),
            isIdentityCurrent: identityCurrent,
          );
        }
      }
      if (!identityCurrent()) {
        return const WebVpnGatewayEnsureResult(ready: null);
      }
      return WebVpnGatewayEnsureResult(ready: true, selectedMode: lease.mode);
    } on AuthRateLimitException catch (rateLimit) {
      return WebVpnGatewayEnsureResult(
        ready: null,
        selectedMode: ZhengfangMode.webVpn,
        failure: RouteFailure(RouteFailureReason.webVpnGatewayFailed),
        rateLimit: rateLimit,
      );
    } on CasAuthExpiredException {
      if (identityCurrent()) {
        markGatewayLoggedOut();
      }
      return const WebVpnGatewayEnsureResult(
        ready: false,
        selectedMode: ZhengfangMode.webVpn,
      );
    } on RouteFailure catch (failure) {
      return WebVpnGatewayEnsureResult(ready: null, failure: failure);
    } catch (_) {
      return WebVpnGatewayEnsureResult(
        ready: null,
        failure: RouteFailure(RouteFailureReason.webVpnGatewayFailed),
      );
    }
  }

  /// 将 unifiedAuth CookieJar 中的 WebVPN / 目标 URL Cookie 同步至 WebView。
  Future<void> syncCookiesToWebView({
    required String resolvedUrl,
    bool Function()? isIdentityCurrent,
  }) async {
    await DioClient.instance.ensureInitialized();
    final uri = Uri.tryParse(resolvedUrl);
    if (uri == null || !uri.hasScheme) return;
    if (isIdentityCurrent != null && !isIdentityCurrent()) return;
    await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(resolvedUrl);
    final webVpnRoot = '$webVpnBase/';
    if (resolvedUrl != webVpnRoot) {
      if (isIdentityCurrent != null && !isIdentityCurrent()) return;
      await UnifiedAuthService.instance.syncCookiesToWebViewForUrl(webVpnRoot);
    }
  }

  /// 清理 WebView 的 WebVPN Cookie。
  Future<void> clearWebViewCookies() async {
    try {
      final cookieManager = CookieManager.instance();
      final webVpnHost = Uri.parse(webVpnBase).host;
      final origins = ['$webVpnBase/', '$webVpnBase$_webVpnCasPath'];
      for (final origin in origins) {
        final existing = await cookieManager.getCookies(url: WebUri(origin));
        for (final cookie in existing) {
          final rawDomain = (cookie.domain ?? '').trim();
          final cookiePath = (cookie.path ?? '').trim().isNotEmpty
              ? cookie.path!.trim()
              : '/';
          final domains = <String?>{
            null,
            webVpnHost,
            '.$webVpnHost',
            if (rawDomain.isNotEmpty) ...[
              rawDomain,
              WebViewCookieSync.normalizeDomain(rawDomain),
            ],
          };
          for (final domain in domains) {
            await cookieManager.deleteCookie(
              url: WebUri(origin),
              name: cookie.name,
              domain: domain,
              path: cookiePath,
            );
          }
        }
      }
      await WebViewCookieBridge.instance.flush(probeUrls: origins);
    } catch (_) {}
  }

  @visibleForTesting
  void debugReset() {
    _gatewaySessionActive = false;
  }
}
