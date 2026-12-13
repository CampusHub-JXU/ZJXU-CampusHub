import 'dart:io' as io;

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../logging/app_logger.dart';
import 'webview_cookie_bridge.dart';

/// WebView Cookie 同步失败异常（strict / verify 模式使用）。
class WebViewCookieSyncException implements Exception {
  const WebViewCookieSyncException(this.message);

  final String message;

  @override
  String toString() => 'WebViewCookieSyncException: $message';
}

/// 统一的 Dio [CookieJar] → WebView [CookieManager] 作用域同步器。
///
/// 职责：
/// - 保留 host-only（`domain == null`）与 domain-scoped（`domain != null`）作用域，
///   host-only Cookie 写入时传 `domain: null`，不再错误回落为 `uri.host`；
/// - 保留 `path` / `isSecure` / `isHttpOnly` / `expiresDate` / `maxAge` 属性；
/// - 跳过并清理已过期或空值 Cookie（避免触发 Android `CookieManager` 断言）；
/// - 清理 WebView 中已从 Dio jar 消失的陈旧 Cookie（逐条 `deleteCookie` 显式 await，
///   避免 `MyCookieManager.deleteCookies` 传 null callback 提前返回）；
/// - 写删完成后通过 [WebViewCookieBridge.flush] 等待 Android `CookieManager.flush()`
///   及 Chromium Cookie 线程屏障，随后在 `strict` / `verify` 模式下做回读校验。
class WebViewCookieSync {
  WebViewCookieSync._();

  static bool isCookieExpired(io.Cookie cookie, {DateTime? now}) {
    final current = now ?? DateTime.now();
    if (cookie.maxAge != null && cookie.maxAge! < 1) {
      return true;
    }
    final expires = cookie.expires;
    if (expires != null && !expires.isAfter(current)) {
      return true;
    }
    return false;
  }

  static String? resolveScopedDomain(io.Cookie cookie) {
    final raw = (cookie.domain ?? '').trim();
    return raw.isEmpty ? null : raw;
  }

  static String resolveCookiePath(io.Cookie cookie, Uri requestUri) {
    final raw = (cookie.path ?? '').trim();
    if (raw.isNotEmpty) {
      return raw.startsWith('/') ? raw : '/$raw';
    }
    return defaultPathForUri(requestUri);
  }

  static String defaultPathForUri(Uri uri) {
    final path = uri.path;
    if (path.isEmpty || !path.startsWith('/')) return '/';
    final lastSlash = path.lastIndexOf('/');
    if (lastSlash <= 0) return '/';
    return path.substring(0, lastSlash);
  }

  static WebUri buildTargetWebUri(Uri requestUri, String path) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final portSegment = requestUri.hasPort ? ':${requestUri.port}' : '';
    return WebUri(
      '${requestUri.scheme}://${requestUri.host}$portSegment$normalizedPath',
    );
  }

  static String normalizeDomain(String domain) =>
      domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');

  /// 按 RFC 6265 判断 Cookie 路径是否适用于 [uri]。
  ///
  /// Android `CookieManager.getCookies` 返回的 Cookie 常不带 path（`null`），
  /// 此时视为已由平台按 URL 过滤过，返回 `true`；iOS `WKHTTPCookieStore` 会返回
  /// 整个 host 下所有 path 的 Cookie，需用此函数过滤非当前路径作用域。
  static bool cookiePathMatchesUri(String? cookiePath, Uri uri) {
    final raw = (cookiePath ?? '').trim();
    if (raw.isEmpty || raw == '/') return true;
    final normalizedCookiePath = raw.startsWith('/') ? raw : '/$raw';
    final uriPath = uri.path.isEmpty ? '/' : uri.path;
    if (uriPath == normalizedCookiePath) return true;
    if (normalizedCookiePath.endsWith('/')) {
      return uriPath.startsWith(normalizedCookiePath);
    }
    return uriPath.startsWith('$normalizedCookiePath/');
  }

  static bool isOwnedCookieForHost(
    Cookie existing,
    String requestHost, {
    required bool allowParentDomain,
  }) {
    final host = requestHost.trim().toLowerCase();
    final rawDomain = (existing.domain ?? '').trim();
    if (rawDomain.isEmpty) {
      return true;
    }
    final normalized = normalizeDomain(rawDomain);
    if (normalized == host) {
      return true;
    }
    if (allowParentDomain && host.endsWith('.$normalized')) {
      return true;
    }
    return false;
  }

  static Future<void> syncFromJar({
    required CookieManager cookieManager,
    required CookieJar cookieJar,
    required List<Uri> uris,
    bool Function()? isIdentityCurrent,
    bool strict = false,
    bool verify = false,
    bool requireAnyCookie = false,
    bool allowParentDomainCleanup = false,
    Never Function(String message)? onStrictError,
    void Function(String message, Object error)? onBestEffortError,
  }) async {
    Never failStrict(String message) {
      if (onStrictError != null) {
        onStrictError(message);
      }
      throw WebViewCookieSyncException(message);
    }

    void checkIdentity() {
      if (isIdentityCurrent != null && !isIdentityCurrent()) {
        if (strict || verify) {
          failStrict('Cookie 同步期间身份已变化');
        }
        throw const _SyncAborted();
      }
    }

    final mustVerify = strict || verify;
    final now = DateTime.now();
    final probeUrls = <String>{};
    final syncedEntries =
        <
          ({
            Uri uri,
            List<io.Cookie> activeCookies,
            List<io.Cookie> inactiveCookies,
          })
        >[];
    var loadedAnyActiveCookie = false;

    try {
      // 第一阶段：加载并清理旧 Cookie。先对所有 URI 统一清理再统一写入，
      // 避免 iOS WKHTTPCookieStore 返回整 host 全部 path 的 Cookie 时，
      // 后一个同 host URI 的清理阶段误删前一个 URI 刚写入的 Cookie。
      for (final uri in uris) {
        checkIdentity();
        probeUrls.add(uri.toString());
        final rootUrl = buildTargetWebUri(uri, '/').toString();
        probeUrls.add(rootUrl);

        final rawCookies = await cookieJar.loadForRequest(uri);
        checkIdentity();

        final activeCookies = <io.Cookie>[];
        final inactiveCookies = <io.Cookie>[];
        for (final cookie in rawCookies) {
          if (cookie.name.trim().isEmpty ||
              cookie.value.isEmpty ||
              isCookieExpired(cookie, now: now)) {
            inactiveCookies.add(cookie);
          } else {
            activeCookies.add(cookie);
          }
        }
        if (activeCookies.isNotEmpty) {
          loadedAnyActiveCookie = true;
        }
        syncedEntries.add((
          uri: uri,
          activeCookies: activeCookies,
          inactiveCookies: inactiveCookies,
        ));

        await _reconcileCookiesForUri(
          cookieManager: cookieManager,
          uri: uri,
          activeCookies: activeCookies,
          inactiveCookies: inactiveCookies,
          strict: strict,
          verify: verify,
          allowParentDomainCleanup: allowParentDomainCleanup,
          checkIdentity: checkIdentity,
          failStrict: failStrict,
        );
      }

      // 第二阶段：统一写入全部活跃 Cookie。
      for (final entry in syncedEntries) {
        final uri = entry.uri;
        for (final cookie in entry.activeCookies) {
          checkIdentity();
          final scopedDomain = resolveScopedDomain(cookie);
          final targetPath = resolveCookiePath(cookie, uri);
          final targetWebUri = buildTargetWebUri(uri, targetPath);
          try {
            await cookieManager.setCookie(
              url: targetWebUri,
              name: cookie.name,
              value: cookie.value,
              domain: scopedDomain,
              path: targetPath,
              isSecure: cookie.secure,
              isHttpOnly: cookie.httpOnly,
              expiresDate: cookie.expires?.millisecondsSinceEpoch,
              maxAge: cookie.maxAge,
            );
          } catch (error) {
            if (mustVerify) {
              failStrict('同步 WebView Cookie 失败: ${uri.host}${uri.path}');
            }
            onBestEffortError?.call(
              '同步 Cookie 失败 ${uri.host}/${cookie.name}',
              error,
            );
          }
        }
      }

      if (requireAnyCookie && !loadedAnyActiveCookie) {
        failStrict('已认证会话未读到任何可同步的教务 Cookie');
      }

      checkIdentity();
      final flushResult = await WebViewCookieBridge.instance.flush(
        probeUrls: probeUrls.toList(growable: false),
      );
      if (mustVerify && flushResult == WebViewCookieFlushResult.failed) {
        failStrict('WebView Cookie 持久化冲刷失败');
      }

      if (mustVerify) {
        for (final entry in syncedEntries) {
          checkIdentity();
          await _verifySyncedUri(
            cookieManager: cookieManager,
            uri: entry.uri,
            activeCookies: entry.activeCookies,
            allowParentDomainCleanup: allowParentDomainCleanup,
            failStrict: failStrict,
          );
        }
      }
    } on _SyncAborted {
      return;
    }
  }

  static Future<void> _reconcileCookiesForUri({
    required CookieManager cookieManager,
    required Uri uri,
    required List<io.Cookie> activeCookies,
    required List<io.Cookie> inactiveCookies,
    required bool strict,
    required bool verify,
    required bool allowParentDomainCleanup,
    required void Function() checkIdentity,
    required Never Function(String message) failStrict,
  }) async {
    final mustFailOnError = strict || verify;
    final probeUris = <WebUri>[
      WebUri(uri.toString()),
      if (uri.path.isNotEmpty && uri.path != '/') buildTargetWebUri(uri, '/'),
    ];

    final existingCookies = <Cookie>[];
    for (final probeUri in probeUris) {
      checkIdentity();
      try {
        existingCookies.addAll(await cookieManager.getCookies(url: probeUri));
      } on MissingPluginException {
        if (mustFailOnError) {
          failStrict('读取旧 WebView Cookie 失败: ${uri.host}${uri.path}');
        }
      } on UnimplementedError {
        if (mustFailOnError) {
          failStrict('读取旧 WebView Cookie 失败: ${uri.host}${uri.path}');
        }
      } catch (error) {
        if (mustFailOnError) {
          failStrict('读取旧 WebView Cookie 失败: ${uri.host}${uri.path}');
        }
        AppLogger.instance.webview(
          LogLevel.debug,
          '读取旧 WebView Cookie 跳过: ${uri.host} ${error.runtimeType}',
        );
      }
    }

    final defaultPath = defaultPathForUri(uri);
    final host = uri.host;

    // 1. 清理 WebView 中已不在 Dio jar（或已过期/被替换作用域）的陈旧 Cookie。
    for (final existing in existingCookies) {
      if (!isOwnedCookieForHost(
        existing,
        host,
        allowParentDomain: allowParentDomainCleanup,
      )) {
        continue;
      }
      final existingName = existing.name.trim();
      if (existingName.isEmpty) continue;
      final existingDomain = (existing.domain ?? '').trim();
      final existingPath = (existing.path ?? '').trim().isNotEmpty
          ? existing.path!.trim()
          : '/';
      final targetUrl = buildTargetWebUri(uri, existingPath);
      final domainsToDelete = <String?>{
        if (existingDomain.isEmpty) ...[
          null,
          host,
          '.$host',
        ] else ...[
          existingDomain,
          normalizeDomain(existingDomain),
          if (!existingDomain.startsWith('.')) '.$existingDomain',
          null,
        ],
      };
      final pathsToDelete = <String>{existingPath, defaultPath, '/'};
      for (final d in domainsToDelete) {
        if (d != null &&
            !allowParentDomainCleanup &&
            normalizeDomain(d) != normalizeDomain(host)) {
          continue;
        }
        for (final p in pathsToDelete) {
          checkIdentity();
          await _deleteCookieSafely(
            cookieManager: cookieManager,
            url: targetUrl,
            name: existingName,
            domain: d,
            path: p,
            failOnError: mustFailOnError,
            failStrict: failStrict,
            errorContext: '${uri.host}${uri.path}',
          );
        }
      }
    }

    // 2. 写入前定向删除同名旧 Cookie（含 host-only 与 domain 两种作用域，
    //    避免 Android CookieManager 对 HttpOnly/作用域变更的原位覆盖失效）。
    for (final cookie in [...activeCookies, ...inactiveCookies]) {
      checkIdentity();
      final rawDomain = (cookie.domain ?? '').trim();
      final targetPath = resolveCookiePath(cookie, uri);
      final targetWebUri = buildTargetWebUri(uri, targetPath);
      final domainCandidates = <String?>{
        null,
        host,
        '.$host',
        if (rawDomain.isNotEmpty) ...[
          rawDomain,
          normalizeDomain(rawDomain),
          '.${normalizeDomain(rawDomain)}',
        ],
      };
      final pathCandidates = <String>{targetPath, defaultPath, '/'};
      for (final candidate in domainCandidates) {
        if (candidate != null &&
            !allowParentDomainCleanup &&
            normalizeDomain(candidate) != normalizeDomain(host)) {
          continue;
        }
        for (final p in pathCandidates) {
          checkIdentity();
          await _deleteCookieSafely(
            cookieManager: cookieManager,
            url: targetWebUri,
            name: cookie.name,
            domain: candidate,
            path: p,
            failOnError: mustFailOnError,
            failStrict: failStrict,
            errorContext: '${uri.host}${uri.path}',
          );
        }
      }
    }
  }

  static Future<void> _deleteCookieSafely({
    required CookieManager cookieManager,
    required WebUri url,
    required String name,
    required String? domain,
    required String path,
    required bool failOnError,
    required Never Function(String message) failStrict,
    required String errorContext,
  }) async {
    try {
      await cookieManager.deleteCookie(
        url: url,
        name: name,
        domain: domain,
        path: path,
      );
    } catch (_) {
      if (failOnError) {
        failStrict('清理旧 WebView Cookie 失败: $errorContext');
      }
    }
  }

  static Future<void> _verifySyncedUri({
    required CookieManager cookieManager,
    required Uri uri,
    required List<io.Cookie> activeCookies,
    required bool allowParentDomainCleanup,
    required Never Function(String message) failStrict,
  }) async {
    final rawSyncedCookies = <Cookie>[];
    try {
      rawSyncedCookies.addAll(
        await cookieManager.getCookies(url: WebUri(uri.toString())),
      );
    } catch (_) {
      failStrict('校验 WebView Cookie 读取失败: ${uri.host}${uri.path}');
    }
    final syncedCookies = rawSyncedCookies
        .where((cookie) => cookiePathMatchesUri(cookie.path, uri))
        .toList(growable: false);

    final expectedNames = {for (final cookie in activeCookies) cookie.name};
    var mismatchCount = 0;

    for (final expected in activeCookies) {
      final expectedDomain = resolveScopedDomain(expected);
      final matched = syncedCookies.any((synced) {
        if (synced.name != expected.name || synced.value != expected.value) {
          return false;
        }
        final syncedDomain = (synced.domain ?? '').trim();
        if (expectedDomain != null && syncedDomain.isNotEmpty) {
          return normalizeDomain(syncedDomain) ==
              normalizeDomain(expectedDomain);
        }
        return true;
      });
      if (!matched) {
        mismatchCount++;
      }
    }

    final staleRemaining = syncedCookies.where((synced) {
      if (!isOwnedCookieForHost(
        synced,
        uri.host,
        allowParentDomain: allowParentDomainCleanup,
      )) {
        return false;
      }
      return !expectedNames.contains(synced.name);
    }).length;

    if (mismatchCount > 0 || staleRemaining > 0) {
      failStrict(
        'Cookie 同步校验不完整: ${uri.host}${uri.path} '
        '($mismatchCount 项未更新, $staleRemaining 项陈旧未清理)',
      );
    }
  }
}

class _SyncAborted implements Exception {
  const _SyncAborted();
}
