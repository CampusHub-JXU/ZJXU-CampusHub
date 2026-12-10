import 'dart:async';

import 'package:dio/dio.dart';

import '../auth/auth_failure.dart';
import '../auth/connect_mode_resolver.dart';
import '../auth/zhengfang_auth.dart';
import 'cancel_token_x.dart';
import 'campus_network_controller.dart';
import 'campus_query_operation.dart';
import 'network_epoch.dart';
import 'route_failure.dart';

class RouteLease {
  const RouteLease._(
    this.mode,
    this.sessionRevision,
    this.didFallback,
    this.sessionEpoch,
  );

  final ZhengfangMode mode;
  final Object? sessionRevision;
  final bool didFallback;
  final int? sessionEpoch;
}

typedef RouteGatewayPreparation = Future<void> Function(
  CancelToken token,
  DateTime deadline,
);

/// Serializes route transitions per origin and shares ready leases for the same
/// preparation contract and session revision.
class RouteGate {
  RouteGate({
    ConnectModeResolver? resolver,
    this.leaseTtl = const Duration(seconds: 5),
  }) : _resolver = resolver ?? ConnectModeResolver.instance;

  static final instance = RouteGate();

  final ConnectModeResolver _resolver;
  final Duration leaseTtl;
  final _tails = <(String, NetworkEpoch), Future<void>>{};
  final _gatewayProofs = <(String, Object?, ZhengfangMode?), _GatewayProof>{};
  final _flights = <Object, _RouteFlight>{};

  Future<RouteLease> acquire(
    Uri target, {
    Object? scope,
    Object? sessionRevision,
    Object? Function()? settledSessionRevision,
    int? Function()? settledSessionEpoch,
    ZhengfangMode? preferredMode,
    RouteGatewayPreparation? prepareWebVpn,
    Future<ZhengfangMode> Function()? resolveMode,
    bool allowReverseFallback = true,
    CancelToken? cancelToken,
    DateTime? deadline,
    bool retryRouteRevision = true,
  }) async {
    final epoch = CampusNetworkController.instance.operationEpoch;
    epoch.check();
    final operation = CampusQueryOperation.current;
    deadline = operation?.limitDeadline(deadline) ?? deadline;
    final waiterDeadline = deadline;
    cancelToken ??= operation?.token;
    final origin = target.origin;
    final queueKey = (origin, epoch);
    final leaseKey = (
      origin,
      (scope, prepareWebVpn != null, allowReverseFallback),
      preferredMode,
    );
    final version = _resolver.routeVersion(target);
    final proof = _gatewayProofs[leaseKey];
    cancelToken?.throwIfCancelled();
    final mode = preferredMode ?? _resolver.observedMode(target);
    if (_tails[queueKey] == null &&
        mode == ZhengfangMode.webVpn &&
        proof != null &&
        proof.version == version &&
        proof.lease.sessionRevision == sessionRevision &&
        DateTime.now().isBefore(proof.expiresAt)) {
      return proof.lease;
    }

    final flightKey = (leaseKey, sessionRevision, version);
    var flight = _flights[flightKey];
    if (flight == null || flight.token.isCancelled) {
      final pending = _RouteFlight();
      final detach = epoch.cancelOnRetirement(pending.token);
      final previous = _tails[queueKey] ?? Future<void>.value();
      pending.future = previous.then(
        (_) => epoch.run(() async {
          epoch.check();
          pending.token.throwIfCancelled();
          final now = DateTime.now();
          final routeCap = now.add(const Duration(seconds: 20));
          final sharedDeadline =
              waiterDeadline != null && waiterDeadline.isBefore(routeCap)
              ? waiterDeadline
              : routeCap;
          final timer = Timer(sharedDeadline.difference(now), () {
            pending.token.cancel('route preparation timed out');
          });
          final activeVersion = _resolver.routeVersion(target);
          try {
            ZhengfangMode mode;
            var didFallback = false;
            try {
              mode = preferredMode == ZhengfangMode.direct
                  ? await _requireDirect(target)
                  : preferredMode ??
                        await (resolveMode?.call() ??
                            _resolver.resolveOrThrow(target));
              epoch.check();
              pending.token.throwIfCancelled();
              if (mode == ZhengfangMode.webVpn && prepareWebVpn != null) {
                await prepareWebVpn(pending.token, sharedDeadline);
              }
            } on RouteFailure catch (error) {
              pending.token.throwIfCancelled();
              if (!allowReverseFallback ||
                  error.reason != RouteFailureReason.webVpnGatewayFailed ||
                  await _resolver.probeDirect(target) != RouteVerdict.direct) {
                rethrow;
              }
              mode = ZhengfangMode.direct;
              didFallback = true;
            }
            epoch.check();
            pending.token.throwIfCancelled();
            if (activeVersion != _resolver.routeVersion(target)) {
              throw const _RouteChanged();
            }
            if (mode == ZhengfangMode.direct &&
                (didFallback || preferredMode == mode)) {
              _resolver.markDirectReachable(target);
            }
            final lease = RouteLease._(
              mode,
              settledSessionRevision?.call() ?? sessionRevision,
              didFallback,
              settledSessionEpoch?.call(),
            );
            if (mode == ZhengfangMode.webVpn && prepareWebVpn != null) {
              _gatewayProofs[leaseKey] = _GatewayProof(
                lease,
                _resolver.routeVersion(target),
                DateTime.now().add(leaseTtl),
              );
            }
            return lease;
          } catch (error) {
            epoch.check();
            if (AuthFailureClassifier.fromTransport(error) !=
                    AuthFailureKind.localBackpressure &&
                !pending.token.isCancelled &&
                activeVersion != _resolver.routeVersion(target)) {
              throw const _RouteChanged();
            }
            rethrow;
          } finally {
            timer.cancel();
          }
        }),
      );
      late final Future<void> tail;
      void finish() {
        detach();
        if (identical(_flights[flightKey], pending)) _flights.remove(flightKey);
        if (identical(_tails[queueKey], tail)) _tails.remove(queueKey);
      }

      tail = pending.future.then<void>(
        (_) => finish(),
        onError: (Object _) => finish(),
      );
      _tails[queueKey] = tail;
      flight = _flights[flightKey] = pending;
    }

    final active = flight;
    active.waiters++;
    Timer? deadlineTimer;
    try {
      final ifCancelled = cancelToken?.whenCancel.then<RouteLease>(
        (error) => throw error,
      );
      final ifExpired = deadline == null ? null : Completer<RouteLease>();
      if (deadline != null) {
        deadlineTimer = Timer(waiterDeadline!.difference(DateTime.now()), () {
          ifExpired!.completeError(
            RouteFailure(RouteFailureReason.connectionFailed),
          );
        });
      }
      final ifRetired = active.token.whenCancel.then<RouteLease>(
        (error) => throw NetworkEpochChanged.from(error) ?? error,
      );
      final lease = await Future.any([
        active.future,
        ifRetired,
        ?ifCancelled,
        if (ifExpired != null) ifExpired.future,
      ]);
      epoch.check();
      return lease;
    } on _RouteChanged {
      if (!retryRouteRevision) {
        throw RouteFailure(RouteFailureReason.connectionFailed);
      }
      return acquire(
        target,
        scope: scope,
        sessionRevision: sessionRevision,
        settledSessionRevision: settledSessionRevision,
        settledSessionEpoch: settledSessionEpoch,
        preferredMode: preferredMode,
        prepareWebVpn: prepareWebVpn,
        resolveMode: resolveMode,
        allowReverseFallback: allowReverseFallback,
        cancelToken: cancelToken,
        deadline: deadline,
        retryRouteRevision: false,
      );
    } finally {
      deadlineTimer?.cancel();
      if (--active.waiters == 0 && identical(_flights[flightKey], active)) {
        active.token.cancel('route preparation has no waiters');
      }
    }
  }

  /// 丢弃 [target] 所在 origin 的全部缓存租约（不分 scope）。在途准备不受
  /// 影响；下次 [acquire] 重新选路并重新执行网关准备。供业务侧在已证实本次
  /// 路由/网关会话失效（登录 bounce、传输层失败）时传播失效。
  void invalidateTarget(Uri target) {
    final origin = target.origin;
    _gatewayProofs.removeWhere((key, _) => key.$1 == origin);
  }

  /// 丢弃所有已缓存的路由租约（如网关会话失效或切换/重置时）。
  void invalidateAll() {
    _gatewayProofs.clear();
  }

  Future<ZhengfangMode> _requireDirect(Uri target) async {
    final verdict = await _resolver.probeDirect(target);
    if (verdict == RouteVerdict.direct) return ZhengfangMode.direct;
    throw RouteFailure(
      verdict == RouteVerdict.unknownRedirect
          ? RouteFailureReason.unknownRedirect
          : RouteFailureReason.connectionFailed,
    );
  }
}

class _RouteChanged implements Exception {
  const _RouteChanged();
}

class _RouteFlight {
  final token = CancelToken();
  late Future<RouteLease> future;
  int waiters = 0;
}

class _GatewayProof {
  const _GatewayProof(this.lease, this.version, this.expiresAt);

  final RouteLease lease;
  final (NetworkEpoch, int, int) version;
  final DateTime expiresAt;
}
