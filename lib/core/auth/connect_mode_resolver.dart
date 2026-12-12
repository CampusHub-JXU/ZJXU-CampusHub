import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';
import '../network/campus_network_controller.dart';
import '../network/campus_query_operation.dart';
import '../network/network_epoch.dart';
import '../network/dio_client.dart';
import 'auth_failure.dart';
import '../network/route_failure.dart';
import '../network/webvpn_compat.dart';
import 'unified_auth.dart';
import 'zhengfang_auth.dart';

enum RouteVerdict { direct, webVpnRedirected, unreachable, unknownRedirect }

/// 统一编排连接模式判定。
///
/// 默认 [resolve] 仍探测教务 `jwzx`，保持现有教务选路兼容。
/// 传入 [targetUrl] 时按规范化 origin 分别缓存 / 去重，避免一卡通等业务
/// 被教务可达性误伤，也避免路径级资源交叉缓存。
class ConnectModeResolver {
  ConnectModeResolver._();
  static final ConnectModeResolver instance = ConnectModeResolver._();

  static const _cacheTtl = Duration(seconds: 60);
  static const _probeTimeout = Duration(seconds: 6);
  static const _webVpnHost = 'webvpn.zjxu.edu.cn';

  final Map<String, _RouteObservation> _cache = {};
  final Map<String, Future<ZhengfangMode>> _inflight = {};
  final Map<String, Future<RouteVerdict>> _directInflight = {};
  final Map<String, int> _observations = {};
  int _revision = 0;

  /// 直连探测钩子（默认 jwzx），测试可注入。
  @visibleForTesting
  Future<bool> Function()? directReachabilityChecker;

  /// WebVPN 探测钩子，测试可注入。
  @visibleForTesting
  Future<bool> Function()? webVpnReachabilityChecker;

  /// 目标直连探测钩子，测试可注入以免真实联网。
  @visibleForTesting
  Future<bool> Function(String targetUrl)? targetDirectReachabilityChecker;

  @visibleForTesting
  Future<RouteVerdict> Function(Uri target)? directVerdictChecker;

  /// 失效缓存的探测结果，并丢弃进行中的旧探测回写资格。
  void invalidate() {
    _revision++;
    _cache.clear();
    _inflight.clear();
    _directInflight.clear();
    _observations.clear();
  }

  (NetworkEpoch, int, int) routeVersion(Uri target) => (
    CampusNetworkController.instance.epoch,
    _revision,
    _observations[target.origin] ?? 0,
  );

  bool hasCachedMode(Uri target) {
    return observedMode(target) != null;
  }

  ZhengfangMode? observedMode(Uri target, {Object? owner, DateTime? now}) {
    final cached = _cache[target.origin];
    if (cached == null ||
        !cached.epoch.isCurrent ||
        (owner != null && owner != cached.owner) ||
        !(now ?? DateTime.now()).isBefore(cached.expiry)) {
      return null;
    }
    return cached.mode;
  }

  void forgetObservation(Uri target, {Object? owner}) {
    final origin = target.origin;
    if (owner != null && _cache[origin]?.owner != owner) return;
    _cache.remove(origin);
    _observations.update(origin, (revision) => revision + 1, ifAbsent: () => 1);
  }

  /// 业务响应已经证实出口被改道，不再重复发一条直连探测。
  void markWebVpnRedirected(Uri target) {
    _recordObservedMode(target, ZhengfangMode.webVpn);
  }

  /// 调用方已在 WebVPN 失败后重新探测并证明直连可达。
  void markDirectReachable(Uri target) {
    _recordObservedMode(target, ZhengfangMode.direct);
  }

  void recordBusinessMode(
    Uri target,
    ZhengfangMode mode,
    Object owner,
    DateTime now,
  ) => _recordObservedMode(
    target,
    mode,
    owner: owner,
    expires: now.add(const Duration(minutes: 3)),
  );

  void _recordObservedMode(
    Uri target,
    ZhengfangMode mode, {
    Object? owner,
    DateTime? expires,
  }) {
    CampusNetworkController.instance.operationEpoch.check();
    final origin = target.origin;
    final previous = _cache[origin];
    if (previous == null ||
        previous.mode != mode ||
        _inflight.containsKey(origin)) {
      _observations.update(
        origin,
        (revision) => revision + 1,
        ifAbsent: () => 1,
      );
    }
    _cache[origin] = _RouteObservation(
      mode,
      CampusNetworkController.instance.operationEpoch,
      expires ?? DateTime.now().add(_cacheTtl),
      owner,
    );
    _inflight.remove(origin);
  }

  /// 按优先级解析当前应使用的连接模式。
  ///
  /// 未传 [targetUrl] 时保持教务 `jwzx` 探测：
  /// 1. 直连 `jwzx` 可达且不被重定向到 WebVPN → [ZhengfangMode.direct]。
  /// 2. 否则 WebVPN 可达 → [ZhengfangMode.webVpn]。
  /// 3. 两者都不可达 → `null`（调用方决定是否提示）。
  ///
  /// 传入 [targetUrl] 时按该目标 origin 独立判定；结果缓存 60 秒，
  /// [forceRefresh] 或网络变化时重新探测。`null` 不缓存。
  Future<ZhengfangMode?> resolve({
    bool forceRefresh = false,
    String? targetUrl,
  }) async {
    try {
      return await resolveOrThrow(
        Uri.parse(
          targetUrl?.trim().isNotEmpty == true
              ? targetUrl!.trim()
              : ZhengfangAuth.directAcademicServiceUrl,
        ),
        forceRefresh: forceRefresh,
      );
    } on RouteFailure {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<ZhengfangMode> resolveOrThrow(
    Uri target, {
    bool forceRefresh = false,
  }) async {
    if ((target.scheme != 'http' && target.scheme != 'https') ||
        target.host.isEmpty) {
      throw RouteFailure(RouteFailureReason.connectionFailed);
    }
    final key = target.origin;
    final existing = _inflight[key];
    if (existing != null) return existing;
    if (!forceRefresh) {
      final cached = observedMode(target);
      if (cached != null) return cached;
    }

    final version = routeVersion(target);
    final future = _select(target, version);
    _inflight[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inflight[key], future)) {
        _inflight.remove(key);
      }
    }
  }

  Future<ZhengfangMode> _select(
    Uri target,
    (NetworkEpoch, int, int) version,
  ) async {
    final verdict = await probeDirect(target);
    version.$1.check();
    if (version.$2 != _revision) {
      throw RouteFailure(RouteFailureReason.connectionFailed);
    }
    final ZhengfangMode mode;
    if (verdict == RouteVerdict.direct) {
      mode = ZhengfangMode.direct;
    } else {
      if (verdict != RouteVerdict.webVpnRedirected) {
        final hook = webVpnReachabilityChecker;
        final failure = hook != null
            ? (await hook() ? null : RouteFailureReason.connectionFailed)
            : await WebVpnCompat.instance.probeGatewayFailure();
        if (failure != null) {
          throw RouteFailure(
            verdict == RouteVerdict.unknownRedirect
                ? RouteFailureReason.unknownRedirect
                : failure,
          );
        }
      }
      mode = ZhengfangMode.webVpn;
    }
    version.$1.check();
    if (version.$2 != _revision) {
      throw RouteFailure(RouteFailureReason.connectionFailed);
    }
    CampusQueryOperation.current?.record(
      'route',
      status: mode.name,
      generation: version.$1.id,
    );
    if (routeVersion(target) == version &&
        verdict != RouteVerdict.unknownRedirect) {
      final lastMode = _cache[target.origin]?.mode;
      if (lastMode != null && lastMode != mode) {
        _observations.update(
          target.origin,
          (revision) => revision + 1,
          ifAbsent: () => 1,
        );
      }
      _cache[target.origin] = _RouteObservation(
        mode,
        version.$1,
        DateTime.now().add(_cacheTtl),
        null,
      );
    }
    return mode;
  }

  /// Fresh direct probe for a reverse fallback. It bypasses the route cache.
  Future<RouteVerdict> probeDirect(Uri target) async {
    final origin = target.origin;
    final existing = _directInflight[origin];
    if (existing != null) return existing;
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    final revision = _revision;
    final future = _probeDirect(target, epoch).then((verdict) {
      epoch.check();
      return revision == _revision ? verdict : RouteVerdict.unreachable;
    });
    _directInflight[origin] = future;
    try {
      return await future;
    } finally {
      if (identical(_directInflight[origin], future)) {
        _directInflight.remove(origin);
      }
    }
  }

  Future<RouteVerdict> _probeDirect(Uri target, NetworkEpoch epoch) async {
    final verdictCheck = directVerdictChecker;
    if (verdictCheck != null) return verdictCheck(target);
    final academicCheck = directReachabilityChecker;
    final targetCheck = targetDirectReachabilityChecker;
    final academicTarget =
        target.origin ==
        Uri.parse(ZhengfangAuth.directAcademicServiceUrl).origin;
    if (academicTarget && academicCheck != null) {
      return await academicCheck()
          ? RouteVerdict.direct
          : RouteVerdict.unreachable;
    }
    if (targetCheck != null) {
      return await targetCheck(target.toString())
          ? RouteVerdict.direct
          : RouteVerdict.unreachable;
    }
    final requestUri = target.removeFragment();

    final token = CancelToken();
    final detach = epoch.cancelOnRetirement(token);
    final dio = DioClient.instance.createCampusProbe(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        sendTimeout: const Duration(seconds: 5),
        followRedirects: false,
        maxRedirects: 0,
        validateStatus: (status) => status != null && status < 1000,
      ),
    );

    try {
      var activeUri = requestUri;
      var response = await dio
          .get<String>(activeUri.toString(), cancelToken: token)
          .timeout(
            _probeTimeout,
            onTimeout: () {
              if (!token.isCancelled) {
                token.cancel('connect-mode probe timeout');
              }
              throw TimeoutException('connect-mode probe timeout');
            },
          );
      var location = response.headers.value('location') ?? '';
      final status = response.statusCode ?? 0;
      if (status >= 300 && status < 400 && location.isNotEmpty) {
        final parsed = Uri.tryParse(location.trim());
        final resolved = parsed == null ? null : activeUri.resolveUri(parsed);
        if (resolved != null &&
            activeUri.scheme == 'http' &&
            resolved.scheme == 'https' &&
            activeUri.host.toLowerCase() == resolved.host.toLowerCase()) {
          activeUri = resolved;
          response = await dio
              .get<String>(activeUri.toString(), cancelToken: token)
              .timeout(
                _probeTimeout,
                onTimeout: () {
                  if (!token.isCancelled) {
                    token.cancel('connect-mode probe timeout');
                  }
                  throw TimeoutException('connect-mode probe timeout');
                },
              );
          location = response.headers.value('location') ?? '';
        }
      }
      final verdict = classifyDirectReachable(
        statusCode: response.statusCode ?? 0,
        location: location,
        requestUri: activeUri,
      );
      final redirectHost = _redirectHostForLog(activeUri, location);
      AppLogger.instance.auth(
        LogLevel.info,
        '目标直连探测 ${requestUri.origin}: '
        '${verdict.name} (${response.statusCode}$redirectHost)',
      );
      return verdict;
    } on DioException catch (e, stack) {
      epoch.allowFailureTranslation(e, stack);
      if (AuthFailureClassifier.fromTransport(e) ==
          AuthFailureKind.localBackpressure) {
        rethrow;
      }
      AppLogger.instance.auth(
        LogLevel.warn,
        '目标直连探测失败 ${requestUri.origin}: ${e.type}',
      );
      return RouteVerdict.unreachable;
    } catch (e, stack) {
      epoch.allowFailureTranslation(e, stack);
      AppLogger.instance.auth(
        LogLevel.warn,
        '目标直连探测失败 ${requestUri.origin}: ${e.runtimeType}',
      );
      return RouteVerdict.unreachable;
    } finally {
      detach();
      if (!token.isCancelled) {
        token.cancel('connect-mode probe closed');
      }
      dio.close(force: true);
    }
  }

  /// 直连探测只判断可达，不判断已认证。
  ///
  /// - 目标自身的正常 HTTP（含 4xx/5xx）→ 可达
  /// - 跳到真实 CAS 登录页 → 可达（未登录）
  /// - 跳到 WebVPN → 不可达（应由 WebVPN 承接）
  /// - 跳到任意未知站点 → 不可达，防止 3xx 误判
  static RouteVerdict classifyDirectReachable({
    required int statusCode,
    String location = '',
    required Uri requestUri,
  }) {
    if (statusCode >= 200 && statusCode < 300 ||
        statusCode == 304 ||
        (statusCode == 901 && requestUri.host == 'jwzx.zjxu.edu.cn') ||
        statusCode >= 400 && statusCode < 600) {
      return RouteVerdict.direct;
    }
    if (statusCode < 300 || statusCode >= 400) return RouteVerdict.unreachable;

    final rawLocation = location.trim();
    final parsed = Uri.tryParse(rawLocation);
    if (rawLocation.isEmpty || parsed == null) {
      return RouteVerdict.unknownRedirect;
    }
    final resolved = requestUri.resolveUri(parsed);
    if (resolved.host == _webVpnHost) return RouteVerdict.webVpnRedirected;
    if (isUnifiedAuthLoginEntryUrl(resolved.toString()) ||
        _isSameOrigin(requestUri, resolved) ||
        (requestUri.scheme == 'http' &&
            resolved.scheme == 'https' &&
            requestUri.host.toLowerCase() == resolved.host.toLowerCase())) {
      return RouteVerdict.direct;
    }
    return RouteVerdict.unknownRedirect;
  }

  /// A business response may change the route only for its own origin.
  static bool isWebVpnRedirectForTarget(Uri request, String location) {
    if (request.host.isEmpty ||
        request.host == _webVpnHost ||
        (request.scheme != 'http' && request.scheme != 'https')) {
      return false;
    }
    final reference = Uri.tryParse(location.trim());
    if (reference == null) return false;
    final target = request.resolveUri(reference);
    if (target.scheme != 'https' ||
        target.host != _webVpnHost ||
        target.port != 443 ||
        target.userInfo.isNotEmpty) {
      return false;
    }
    final expected = Uri.parse(
      WebVpnCompat.instance.buildProxyUrl(request.origin),
    );
    if (expected.host != _webVpnHost) return false;
    final prefix = expected.path.toLowerCase();
    final path = target.path.toLowerCase();
    return path == prefix || path.startsWith('$prefix/');
  }

  /// 日志用：只记跳转目标的 host，不记 path / query。畸形 Location 不抛异常，
  /// 避免诊断日志改变探测结果。
  static String _redirectHostForLog(Uri requestUri, String location) {
    final raw = location.trim();
    if (raw.isEmpty) return '';
    final parsed = Uri.tryParse(raw);
    if (parsed == null) return ' → (invalid location)';
    return ' → ${requestUri.resolveUri(parsed).host}';
  }

  static bool _isSameOrigin(Uri a, Uri b) {
    return a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
        a.host.toLowerCase() == b.host.toLowerCase() &&
        a.port == b.port;
  }

  @visibleForTesting
  void debugReset() {
    invalidate();
    directReachabilityChecker = null;
    webVpnReachabilityChecker = null;
    targetDirectReachabilityChecker = null;
    directVerdictChecker = null;
  }
}

final class _RouteObservation {
  const _RouteObservation(this.mode, this.epoch, this.expiry, this.owner);
  final ZhengfangMode mode;
  final NetworkEpoch epoch;
  final DateTime expiry;
  final Object? owner;
}
