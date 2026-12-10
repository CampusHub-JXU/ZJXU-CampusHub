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
    : _deadline = _clock().add(const Duration(seconds: 25));

  static final _key = Object();
  static CampusQueryOperation? get current =>
      Zone.current[_key] as CampusQueryOperation?;
  static final _replays = Queue<DateTime>();
  static const _window = Duration(seconds: 10);
  static const _maxNetworkReplays = 6;
  final DateTime Function() _clock;
  final DateTime _deadline;
  final CancelToken token = CancelToken();
  final String traceId = 'cq-$_traceProcess-${++_traceSequence}';
  static final _traceProcess = Random.secure()
      .nextInt(1 << 32)
      .toRadixString(16);
  static int _traceSequence = 0;
  int _attempt = 0;
  int get attempt => _attempt;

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
      retryCount: _attempt,
    );
  }

  final _used = <(CampusQueryReplay, NetworkEpoch?)>{};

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
      if (cancelToken == null) return action();
      // 嵌套调用必须同时受外层 deadline/取消令牌与内层 cancelToken 约束：
      // 任一方取消或到期都立即终止嵌套查询，且内层失败不得污染外层操作状态。
      final settled = Completer<T>();
      void settleOnce(void Function() settle) {
        if (!settled.isCompleted) settle();
      }

      void settleCancelled(DioException error) =>
          settleOnce(() => settled.completeError(error.error ?? error));

      unawaited(
        action().then(
          (value) => settleOnce(() => settled.complete(value)),
          onError: (Object error, StackTrace stack) =>
              settleOnce(() => settled.completeError(error, stack)),
        ),
      );
      unawaited(cancelToken.whenCancel.then(settleCancelled));
      unawaited(inherited.token.whenCancel.then(settleCancelled));
      return settled.future;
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
