import 'dart:async';

import 'package:dio/dio.dart';

import 'campus_transport_exception.dart';

/// A handle to one observation of the physical network. Only the controller
/// publishes replacement epochs. An operation retains its handle across awaits.
final class NetworkEpoch {
  NetworkEpoch(this.id);

  final int id;
  final _listeners = <void Function(NetworkEpochChanged)>{};
  NetworkEpochChanged? _change;

  /// Stable physical-network observation shared by every epoch instance.
  /// The controller advances this only when it observes a newer native
  /// generation, so identity comparisons across epoch replacements stay
  /// valid without maintaining a second generation truth source.
  static int observation = 0;

  static void observeGeneration(int generation) {
    if (generation > observation) observation = generation;
  }

  static final _scopeKey = Object();
  static const requestKey = 'campusNetworkEpoch';
  static NetworkEpoch? get scoped => Zone.current[_scopeKey] as NetworkEpoch?;

  bool get isCurrent => _change == null;

  T run<T>(T Function() action) =>
      runZoned(action, zoneValues: {_scopeKey: this});

  void check() {
    if (_change case final change?) throw change;
  }

  /// Exception translation boundaries may translate a business failure only
  /// while the operation still owns its epoch. Preserve native send evidence.
  void allowFailureTranslation(Object error, StackTrace stackTrace) {
    if (NetworkEpochChanged.from(error) case final change?) {
      Error.throwWithStackTrace(change, stackTrace);
    }
    check();
  }

  void retire(int observed) {
    if (!isCurrent) return;
    final change = NetworkEpochChanged(attempted: id, observed: observed);
    _change = change;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      listener(change);
    }
  }

  /// Cancel an owned client while its request is in flight. Unsubscribe when
  /// settled so the active epoch doesn't retain completed requests.
  void Function() cancelOnRetirement(CancelToken token) {
    return onRetirement(token.cancel);
  }

  void Function() onRetirement(void Function(NetworkEpochChanged) cancel) {
    if (_change case final change?) {
      cancel(change);
    } else {
      _listeners.add(cancel);
    }
    return () => _listeners.remove(cancel);
  }
}

final class NetworkEpochChanged extends CampusTransportException {
  const NetworkEpochChanged({
    required this.attempted,
    required int observed,
    this.requestHeadersStarted,
    super.routeMode,
  }) : super(
         kind: CampusTransportErrorKind.networkChanged,
         message: '网络刚刚发生切换，请重试',
         networkGeneration: observed,
         detail: 'generation_changed',
       );

  final int attempted;
  int get observed => networkGeneration!;
  final bool? requestHeadersStarted;

  static NetworkEpochChanged? from(Object? error) => switch (error) {
    final NetworkEpochChanged change => change,
    DioException(:final error) => from(error),
    _ => null,
  };
}
