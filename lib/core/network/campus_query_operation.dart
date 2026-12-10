import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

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
  final _used = <(CampusQueryReplay, NetworkEpoch?)>{};

  Duration get remaining => _deadline.difference(_clock());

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
  }) async {
    final inherited = current;
    if (inherited != null) return action();
    final operation = CampusQueryOperation._(clock ?? DateTime.now);
    final controller = CampusNetworkController.instance;
    final initial = controller.operationEpoch;
    final expired = Completer<T>();
    final timer = Timer(operation.remaining, () {
      final error = TimeoutException('校园查询已超过总时限');
      operation.token.cancel(error);
      expired.completeError(error);
    });
    Future<T> attempt(NetworkEpoch epoch) => epoch.run(() async {
      epoch.check();
      final value = await action();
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
        );
        if (replacement == null || operation.token.isCancelled) rethrow;
        return attempt(replacement);
      }
    }

    try {
      return await Future.any([
        expired.future,
        runZoned(run, zoneValues: {_key: operation}),
      ]);
    } finally {
      timer.cancel();
      operation.token.cancel('Campus query settled');
    }
  }

  @visibleForTesting
  static void debugReset() => _replays.clear();
}

enum CampusQueryReplay { route, authentication, network }
