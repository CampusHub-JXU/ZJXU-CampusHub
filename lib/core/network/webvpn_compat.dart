import 'dart:async';
import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../auth/auth_failure.dart';
import '../auth/cas_auth_broker.dart';
import '../auth/cas_routed_access.dart';
import '../auth/unified_auth.dart';
import '../auth/webview_cookie_bridge.dart';
import '../auth/webview_cookie_sync.dart';
import '../auth/zhengfang_auth.dart';
import '../logging/app_logger.dart';
import 'dio_client.dart';
import 'campus_network_controller.dart';
import 'route_failure.dart';
import 'route_gate.dart';
import 'webvpn_routes.dart';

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
/// 白天教务默认直连；学校夜间把 `jwzx` 直连 302/307 改道到 WebVPN 时，
/// 认证编排放到运行时按需补建网关会话并走代理。本模块共用全局唯一
/// [RouteGate.instance]，逐 host 映射集中在 [WebVpnRoutes]。
class WebVpnCompat {
  WebVpnCompat._();

  static final WebVpnCompat instance = WebVpnCompat._();

  static const String webVpnBase = 'https://webvpn.zjxu.edu.cn';
  static const String webVpnGatewayServiceUrl =
      'https://webvpn.zjxu.edu.cn/login?cas_login=true';
  static const String webVpnGatewayLoginUrl =
      'https://webvpn.zjxu.edu.cn/login';
  static const String _webVpnCasPath = '/login';

  /// 是否为教务 `jwzx` 的 WebVPN 代理地址。
  static bool isAcademicProxy(Uri uri) => WebVpnRoutes.isAcademicProxy(uri);

  /// 学校是否把 `jwzx` 的直连响应改道到 WebVPN。
  static bool requiresAcademicProxy(
    Uri source,
    int? status,
    String? location,
  ) => WebVpnRoutes.requiresAcademicProxy(source, status, location);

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
  String buildProxyUrl(String rawUrl) => WebVpnRoutes.buildProxyUrl(rawUrl);

  /// 探测 WebVPN 网关可达性。
  Future<RouteFailureReason?> probeGatewayFailure() async {
    final token = CancelToken();
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    final detach = epoch.cancelOnRetirement(token);
    final dio = DioClient.instance.createCampusProbe(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
        followRedirects: false,
        validateStatus: (s) => s != null && s < 600,
      ),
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
      epoch.check();
      final uri = resp.realUri;
      AppLogger.instance.auth(
        LogLevel.info,
        'WebVPN 连通性 status=${resp.statusCode} at ${uri.host}${uri.path}',
      );
      return (resp.statusCode ?? 0) < 400
          ? null
          : RouteFailureReason.webVpnGatewayFailed;
    } catch (e, stack) {
      epoch.allowFailureTranslation(e, stack);
      if (AuthFailureClassifier.fromTransport(e) ==
          AuthFailureKind.localBackpressure) {
        rethrow;
      }
      AppLogger.instance.auth(
        LogLevel.warn,
        'WebVPN 不可达 webvpn.zjxu.edu.cn: ${e is DioException ? e.type : e.runtimeType}',
      );
      return RouteFailureReason.connectionFailed;
    } finally {
      detach();
      token.cancel('WebVPN reachability probe settled');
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
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    await DioClient.instance.ensureInitialized();
    final unified = UnifiedAuthService.instance;
    final unifiedRevision = unified.sessionRevision;
    bool identityCurrent() {
      epoch.check();
      return unified.sessionRevision == unifiedRevision;
    }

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
    } on AuthRateLimitException catch (rateLimit, stack) {
      epoch.allowFailureTranslation(rateLimit, stack);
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
    } on RouteFailure catch (failure, stack) {
      epoch.allowFailureTranslation(failure, stack);
      return WebVpnGatewayEnsureResult(ready: null, failure: failure);
    } catch (error, stack) {
      epoch.allowFailureTranslation(error, stack);
      if (AuthFailureClassifier.fromTransport(error) ==
          AuthFailureKind.localBackpressure) {
        rethrow;
      }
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
