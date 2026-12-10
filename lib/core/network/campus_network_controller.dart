import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../auth/auth_operation_coordinator.dart';
import '../auth/auth_rate_limiter.dart';
import 'cancel_token_x.dart';
import '../auth/connect_mode_resolver.dart';
import '../logging/app_logger.dart';
import 'network_epoch.dart';
import 'route_gate.dart';

/// 脱敏后的 Android 校园直连网络快照。
@immutable
class CampusNetworkSnapshot {
  const CampusNetworkSnapshot({
    required this.generation,
    required this.hasPhysicalNetwork,
    required this.transportType,
    required this.validated,
    required this.vpnActive,
    required this.defaultNetworkIsVpn,
    required this.hasIpv4,
    required this.hasIpv6,
    required this.privateDnsActive,
    required this.privateDnsServerName,
    required this.vpnBypassPolicyStatus,
    this.processEpochId,
  });

  factory CampusNetworkSnapshot.fromMap(Map<Object?, Object?> map) {
    return CampusNetworkSnapshot(
      generation: (map['generation'] as num?)?.toInt() ?? 0,
      processEpochId: map['processEpochId'] as String?,
      hasPhysicalNetwork: map['hasPhysicalNetwork'] == true,
      transportType: map['transportType']?.toString() ?? 'none',
      validated: map['validated'] == true,
      vpnActive: map['vpnActive'] == true,
      defaultNetworkIsVpn: map['defaultNetworkIsVpn'] == true,
      hasIpv4: map['hasIpv4'] == true,
      hasIpv6: map['hasIpv6'] == true,
      privateDnsActive: map['privateDnsActive'] == true,
      privateDnsServerName: (map['privateDnsServerName'] as String?)?.trim(),
      vpnBypassPolicyStatus:
          map['vpnBypassPolicyStatus']?.toString() ?? 'unknown',
    );
  }

  final int generation;
  final String? processEpochId;
  final bool hasPhysicalNetwork;
  final String transportType;
  final bool validated;
  final bool vpnActive;
  final bool defaultNetworkIsVpn;
  final bool hasIpv4;
  final bool hasIpv6;
  final bool privateDnsActive;
  final String? privateDnsServerName;
  final String vpnBypassPolicyStatus;

  bool get isBypassBlocked => vpnBypassPolicyStatus == 'vpn_policy_blocked';
}

/// Projects authoritative Android snapshots into per-operation handles.
/// A native refusal can withdraw an old handle before the replacement is ready.
class CampusNetworkController {
  CampusNetworkController._();

  static final CampusNetworkController instance = CampusNetworkController._();

  static const String channelName = 'edu.zjxu.jxucampushub/campus_network';
  static const MethodChannel _channel = MethodChannel(channelName);

  final ValueNotifier<CampusNetworkSnapshot?> snapshot =
      ValueNotifier<CampusNetworkSnapshot?>(null);

  NetworkEpoch _epoch = NetworkEpoch(0);

  /// The current epoch after its physical availability has been established.
  final usableEpoch = ValueNotifier<NetworkEpoch?>(null);
  int _observedGeneration = 0;
  bool _nativeChannelMissing = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  bool _started = false;

  NetworkEpoch get epoch => _epoch;
  NetworkEpoch get operationEpoch => NetworkEpoch.scoped ?? epoch;
  int get generation => _observedGeneration;

  @visibleForTesting
  bool? debugIsAndroidOverride;

  @visibleForTesting
  Future<Object?> Function(String method, Object? arguments)?
  debugChannelInvoker;

  bool get usesAndroidTransport => debugIsAndroidOverride ?? Platform.isAndroid;
  bool get _isAndroid => usesAndroidTransport;
  bool get publishesSessionImages =>
      _isAndroid && (Platform.isAndroid || debugChannelInvoker != null);

  /// A native refusal can precede its snapshot broadcast. Retire the old
  /// handle immediately. Only a full snapshot can admit work on the new one.
  void observeNativeGeneration(int generation) {
    if (generation <= _observedGeneration) return;
    _observedGeneration = generation;
    NetworkEpoch.observeGeneration(generation);
    _epoch.retire(generation);
    usableEpoch.value = null;
    if (snapshot.value != null) snapshot.value = null;
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    final hook = debugChannelInvoker;
    if (hook != null) {
      return await hook(method, arguments) as T?;
    }
    return _channel.invokeMethod<T>(method, arguments);
  }

  Future<void> start() async {
    if (!_started) {
      _started = true;
      _channel.setMethodCallHandler(_onMethodCall);
      if (!_isAndroid) {
        final connectivity = Connectivity();
        final initial = epoch;
        _connectivity = connectivity.onConnectivityChanged
            .distinct(listEquals)
            .listen((states) {
              _publishEpoch(generation + 1);
              _applyConnectivity(states);
            }, onError: (Object _, StackTrace _) {});
        try {
          final states = await connectivity.checkConnectivity();
          if (identical(epoch, initial)) _applyConnectivity(states);
        } on MissingPluginException {
          if (identical(epoch, initial)) usableEpoch.value = initial;
        }
      }
    }
    if (!_isAndroid) return;
    await refreshSnapshot();
  }

  void _applyConnectivity(List<ConnectivityResult> states) {
    usableEpoch.value = states.any((state) => state != ConnectivityResult.none)
        ? epoch
        : null;
  }

  Future<CampusNetworkSnapshot?> refreshSnapshot() async {
    if (!_isAndroid) return null;
    try {
      final raw = await _invoke<Object?>('getNetworkSnapshot');
      if (raw is Map<Object?, Object?>) {
        _nativeChannelMissing = false;
        final next = CampusNetworkSnapshot.fromMap(raw);
        _applySnapshot(next);
        return snapshot.value;
      }
    } on MissingPluginException {
      if (snapshot.value == null) _nativeChannelMissing = true;
    } catch (error, stackTrace) {
      AppLogger.instance.network(
        LogLevel.warn,
        '获取校园直连网络快照失败',
        error: error,
        stackTrace: stackTrace,
      );
    }
    return null;
  }

  /// Read native state when a reply wins the race against its snapshot event.
  /// Await the first usable replacement within the original operation budget.
  Future<NetworkEpoch?> usableAfter(
    NetworkEpoch previous,
    Duration remaining, {
    CancelToken? cancelToken,
  }) async {
    if (remaining <= Duration.zero || cancelToken?.isCancelled == true) {
      return null;
    }
    if (snapshot.value == null && (!_isAndroid || _nativeChannelMissing)) {
      return !_isAndroid && epoch.id > previous.id && epoch.isCurrent
          ? epoch
          : null;
    }
    final ready = Completer<NetworkEpoch?>();
    unawaited(
      cancelToken?.whenCancel.then((_) {
        if (!ready.isCompleted) ready.complete(null);
      }),
    );
    void notify() {
      final observed = epoch;
      final network = snapshot.value;
      if (observed.id > previous.id &&
          network?.generation == observed.id &&
          network!.hasPhysicalNetwork &&
          observed.isCurrent &&
          !ready.isCompleted) {
        ready.complete(observed);
      }
    }

    snapshot.addListener(notify);
    final timer = Timer(remaining, () {
      if (!ready.isCompleted) ready.complete(null);
    });
    try {
      notify();
      if (!ready.isCompleted) {
        unawaited(
          refreshSnapshot().then((_) {
            if (_nativeChannelMissing && !ready.isCompleted) {
              ready.complete(null);
            }
          }),
        );
      }
      final replacement = await ready.future;
      if (replacement != null &&
          !replacement.isCurrent &&
          epoch.isCurrent &&
          snapshot.value?.hasPhysicalNetwork == true) {
        return epoch;
      }
      return replacement;
    } finally {
      timer.cancel();
      snapshot.removeListener(notify);
    }
  }

  Future<void> retireOlderThan(int generation) async {
    if (!_isAndroid) return;
    try {
      await _invoke<Object?>('retireBeforeGeneration', {
        'generation': generation,
      });
    } on MissingPluginException {
      // ignore on unsupported hosts
    } catch (error, stackTrace) {
      AppLogger.instance.network(
        LogLevel.warn,
        '清理直连连接池失败',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> publishSessionImage(
    String temporaryName,
    NetworkEpoch? epoch, {
    List<CancelToken> cancelTokens = const [],
    Duration? remaining,
  }) async {
    epoch?.check();
    for (final token in cancelTokens) {
      token.throwIfCancelled();
    }
    if (remaining != null && remaining <= Duration.zero) {
      throw TimeoutException('Auth image publication deadline');
    }
    var finished = false;
    final publication = _invoke<Object?>('publishSessionImage', {
      'temporaryName': temporaryName,
      if (epoch != null) 'expectedGeneration': epoch.id,
      if (remaining != null) 'remainingMs': remaining.inMilliseconds,
    });
    for (final token in cancelTokens) {
      unawaited(
        token.whenCancel.then((_) async {
          if (finished) return;
          try {
            await _invoke<Object?>('cancelSessionImage', {
              'temporaryName': temporaryName,
            });
          } on PlatformException catch (error) {
            AppLogger.instance.storage(
              LogLevel.warn,
              '会话取消信号投递失败',
              error: error,
            );
          } on MissingPluginException catch (error) {
            AppLogger.instance.storage(
              LogLevel.warn,
              '会话取消通道不可用',
              error: error,
            );
          }
        }),
      );
    }
    try {
      await publication;
    } on PlatformException catch (error) {
      observeChannelError(error);
      epoch?.check();
      if (error.code == 'session_publish_cancelled') {
        for (final token in cancelTokens) {
          token.throwIfCancelled();
        }
        throw TimeoutException('Auth image publication cancelled or expired');
      }
      rethrow;
    } finally {
      finished = true;
    }
  }

  void observeChannelError(PlatformException error) {
    final details = error.details;
    if (error.code == 'generation_changed' && details is Map) {
      final generation = details['generation'];
      if (generation is int) observeNativeGeneration(generation);
    }
  }

  Future<Map<Object?, Object?>?> runDiagnostics() async {
    if (!_isAndroid) return null;
    final Object? raw;
    try {
      raw = await _invoke<Object?>('runDiagnostics');
    } on PlatformException catch (error) {
      observeChannelError(error);
      rethrow;
    }
    if (raw is Map<Object?, Object?>) {
      final snapRaw = raw['snapshot'];
      if (snapRaw is Map<Object?, Object?>) {
        final diagnosed = CampusNetworkSnapshot.fromMap(snapRaw);
        if (diagnosed.generation < generation) {
          throw PlatformException(
            code: 'generation_changed',
            message: '诊断期间网络代际已变化',
            details: {
              'generation': generation,
              'attemptedGeneration': diagnosed.generation,
            },
          );
        }
        _applySnapshot(diagnosed);
      }
      return raw;
    }
    return null;
  }

  Future<Object?> _onMethodCall(MethodCall call) async {
    if (call.method == 'onNetworkGenerationChanged') {
      final args = call.arguments;
      if (args is Map<Object?, Object?>) {
        final next = CampusNetworkSnapshot.fromMap(args);
        _applySnapshot(next, isNetworkEvent: true);
      }
    }
    return null;
  }

  void _applySnapshot(
    CampusNetworkSnapshot next, {
    bool isNetworkEvent = false,
  }) {
    if (next.generation < _observedGeneration) return;
    // A queued same-generation read may precede a policy-blocked broadcast.
    // Native only clears this sticky policy flag on a generation transition.
    final current = snapshot.value;
    if (current?.generation == next.generation &&
        current!.isBypassBlocked &&
        !next.isBypassBlocked) {
      return;
    }
    _nativeChannelMissing = false;
    final prevGen = epoch.id;
    if (next.generation > prevGen) {
      AuthRateLimiter.instance.observeNetworkAuthority(next.processEpochId);
      _publishEpoch(
        next.generation,
        initialize: prevGen == 0 && !isNetworkEvent,
      );
    }
    if (next.generation > prevGen && (prevGen > 0 || isNetworkEvent)) {
      AppLogger.instance.network(
        LogLevel.info,
        '校园物理网络变化 gen=$prevGen->${next.generation} '
        'transport=${next.transportType} vpnActive=${next.vpnActive}',
      );
    }
    snapshot.value = next;
    usableEpoch.value = next.hasPhysicalNetwork && epoch.isCurrent
        ? epoch
        : null;
  }

  void _publishEpoch(int next, {bool initialize = false}) {
    final old = _epoch;
    _observedGeneration = next;
    NetworkEpoch.observeGeneration(next);
    _epoch = NetworkEpoch(next);
    old.retire(next);
    ConnectModeResolver.instance.invalidate();
    RouteGate.instance.invalidateAll();
    if (!initialize) AuthOperationCoordinator.instance.onNetworkChanged(next);
  }

  @visibleForTesting
  void debugApplySnapshot(
    CampusNetworkSnapshot next, {
    bool notifyRateLimiter = true,
  }) => _applySnapshot(next, isNetworkEvent: notifyRateLimiter);

  @visibleForTesting
  void debugReset() {
    if (_started) {
      _channel.setMethodCallHandler(null);
      _started = false;
    }
    debugIsAndroidOverride = null;
    debugChannelInvoker = null;
    unawaited(_connectivity?.cancel());
    _connectivity = null;
    _epoch.retire(0);
    _epoch = NetworkEpoch(0);
    _observedGeneration = 0;
    NetworkEpoch.observation = 0;
    _nativeChannelMissing = false;
    snapshot.value = null;
    usableEpoch.value = null;
  }
}
