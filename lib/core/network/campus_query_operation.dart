import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';
import 'campus_network_controller.dart';
import 'network_epoch.dart';

/// Logical operation budget shared by route, authentication and epoch recovery.
/// Only read-only production entry points may opt into epoch replay.
final class CampusQueryOperation {
  CampusQueryOperation._(this._clock)
    : _deadline = _clock().add(const Duration(seconds: 25)),
      traceId = 'cq-$_traceProcess-${++_traceSequence}',
      _used = {},
      _parent = null;

  CampusQueryOperation._child(CampusQueryOperation inherited)
    : _clock = inherited._clock,
      _deadline = inherited._deadline,
      traceId = inherited.traceId,
      _used = inherited._used,
      _parent = inherited;

  static final _key = Object();
  static CampusQueryOperation? get current =>
      Zone.current[_key] as CampusQueryOperation?;
  static final _replays = Queue<DateTime>();
  static const _window = Duration(seconds: 10);
  static const _maxNetworkReplays = 6;
  final DateTime Function() _clock;
  final DateTime _deadline;
  final CancelToken token = CancelToken();
  final String traceId;
  final CampusQueryOperation? _parent;
  static final _traceProcess = Random.secure()
      .nextInt(1 << 32)
      .toRadixString(16);
  static int _traceSequence = 0;
  int _attempt = 0;
  int get attempt => _parent?.attempt ?? _attempt;

  void record(String stage, {String? status, String? domain, int? generation}) {
    final logger = AppLogger.instance;
    if (!logger.minimalDiagnosticsReady) return;
    logger.recordMinimalEvent(
      'campus_operation',
      stage: stage,
      status: status,
      domain: domain,
      correlationId: traceId,
      networkGeneration: generation,
      retryCount: attempt,
    );
  }

  final Set<(CampusQueryReplay, NetworkEpoch?)> _used;

  Duration get remaining => _deadline.difference(_clock());

  DateTime limitDeadline(DateTime? requested) {
    if (requested == null || requested.isAfter(_deadline)) return _deadline;
    return requested;
  }

  void check() {
    if (token.isCancelled) throw token.cancelError!;
    if (remaining <= Duration.zero) throw TimeoutException('校园查询已超过总时限');
  }

  bool claim(CampusQueryReplay reason) {
    final key = (
      reason,
      reason == CampusQueryReplay.route ? NetworkEpoch.scoped : null,
    );
    if (token.isCancelled ||
        remaining <= Duration.zero ||
        _used.contains(key)) {
      return false;
    }
    if (reason == CampusQueryReplay.network) {
      final now = _clock();
      while (_replays.isNotEmpty && now.difference(_replays.first) >= _window) {
        _replays.removeFirst();
      }
      if (_replays.length >= _maxNetworkReplays) return false;
      _replays.addLast(now);
    }
    return _used.add(key);
  }

  static Future<T> read<T>(
    Future<T> Function() action, {
    DateTime Function()? clock,
    CancelToken? cancelToken,
  }) async {
    final inherited = current;
    if (inherited != null) {
      inherited.check();
      if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
      final child = CampusQueryOperation._child(inherited);
      // CancelToken exposes a Future, not a removable subscription. Clear
      // the relay on settlement so longer-lived tokens retain no child.
      void Function(DioException)? relay = (error) {
        child.token.cancel(error.error ?? error);
      };
      void forward(DioException error) => relay?.call(error);
      unawaited(inherited.token.whenCancel.then(forward));
      if (cancelToken != null) {
        unawaited(cancelToken.whenCancel.then(forward));
      }
      try {
        return await Future.any<T>([
          child.token.whenCancel.then<T>((error) => throw error.error ?? error),
          runZoned(() async {
            child.check();
            final value = await action();
            child.check();
            return value;
          }, zoneValues: {_key: child}),
        ]);
      } finally {
        relay = null;
        child.token.cancel('Nested campus query settled');
      }
    }
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    final operation = CampusQueryOperation._(clock ?? DateTime.now);
    final controller = CampusNetworkController.instance;
    final initial = controller.operationEpoch;
    final expired = Completer<T>();
    final cancelled = Completer<T>();
    var settled = false;
    unawaited(
      cancelToken?.whenCancel.then((error) {
        if (settled) return;
        operation.token.cancel(error.error ?? error);
        cancelled.completeError(error);
      }),
    );
    final timer = Timer(operation.remaining, () {
      final error = TimeoutException('校园查询已超过总时限');
      operation.token.cancel(error);
      expired.completeError(error);
    });
    Future<T> attempt(NetworkEpoch epoch) => epoch.run(() async {
      operation.check();
      epoch.check();
      final value = await action();
      operation.check();
      epoch.check();
      return value;
    });
    Future<T> run() async {
      try {
        return await attempt(initial);
      } catch (error) {
        final change = NetworkEpochChanged.from(error);
        if (change == null || !operation.claim(CampusQueryReplay.network)) {
          rethrow;
        }
        final replacement = await controller.usableAfter(
          initial,
          operation.remaining,
          cancelToken: operation.token,
        );
        if (replacement == null || operation.token.isCancelled) rethrow;
        operation._attempt++;
        operation.record('replay', generation: replacement.id);
        return attempt(replacement);
      }
    }

    operation.record('start', generation: initial.id);
    try {
      final result = await Future.any([
        expired.future,
        if (cancelToken != null) cancelled.future,
        runZoned(run, zoneValues: {_key: operation}),
      ]);
      operation.record('terminal', status: 'success');
      return result;
    } catch (error) {
      final status = NetworkEpochChanged.from(error) != null
          ? 'generation_changed'
          : error is TimeoutException
          ? 'deadline'
          : operation.token.isCancelled
          ? 'cancelled'
          : 'failed';
      operation.record('terminal', status: status);
      rethrow;
    } finally {
      settled = true;
      timer.cancel();
      operation.token.cancel('Campus query settled');
    }
  }

  @visibleForTesting
  static void debugReset() => _replays.clear();
}

enum CampusQueryReplay { route, authentication, network }
