import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../auth/auth_operation_coordinator.dart';
import '../auth/auth_rate_limiter.dart';
import '../auth/connect_mode_resolver.dart';
import '../logging/app_logger.dart';
import 'network_epoch.dart';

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

/// 校园直连传输通道与网络世代控制器。
///
/// 职责：
/// - 订阅原生 `edu.zjxu.jxucampushub/campus_network` 通道的 `onNetworkGenerationChanged`；
/// - 向 [AcademicCasSsoAdapter] 提供当前 `networkGeneration`；
/// - 网络变化时通过 [AuthRateLimiter.onNetworkChanged] 仅重置网络类退避；
/// - 在非 Android 平台或测试未注册通道时优雅降级为 no-op。
class CampusNetworkController {
  CampusNetworkController._();

  static final CampusNetworkController instance = CampusNetworkController._();

  static const String channelName = 'edu.zjxu.jxucampushub/campus_network';
  static const MethodChannel _channel = MethodChannel(channelName);

  final ValueNotifier<CampusNetworkSnapshot?> snapshot =
      ValueNotifier<CampusNetworkSnapshot?>(null);

  NetworkEpoch _epoch = NetworkEpoch(0);
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  bool _started = false;

  NetworkEpoch get epoch => _epoch;
  NetworkEpoch get operationEpoch => NetworkEpoch.scoped ?? epoch;
  int get generation => epoch.id;

  @visibleForTesting
  bool? debugIsAndroidOverride;

  @visibleForTesting
  Future<Object?> Function(String method, Object? arguments)?
  debugChannelInvoker;

  bool get _isAndroid => debugIsAndroidOverride ?? Platform.isAndroid;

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
        _connectivity = Connectivity().onConnectivityChanged
            .distinct(listEquals)
            .listen(
              (_) => _publishEpoch(generation + 1),
              onError: (Object _, StackTrace _) {},
            );
      }
    }
    if (!_isAndroid) return;
    await refreshSnapshot();
  }

  Future<CampusNetworkSnapshot?> refreshSnapshot() async {
    if (!_isAndroid) return null;
    try {
      final raw = await _invoke<Object?>('getNetworkSnapshot');
      if (raw is Map<Object?, Object?>) {
        final next = CampusNetworkSnapshot.fromMap(raw);
        _applySnapshot(next);
        return snapshot.value;
      }
    } on MissingPluginException {
      // 非宿主 / 测试环境下无原生通道时静默降级。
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
    Duration remaining,
  ) async {
    if (remaining <= Duration.zero) return null;
    final ready = Completer<NetworkEpoch?>();
    void notify() {
      final observed = epoch;
      final network = snapshot.value;
      if (observed.id > previous.id &&
          network?.generation == observed.id &&
          network!.hasPhysicalNetwork &&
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
      if (!ready.isCompleted) unawaited(refreshSnapshot());
      final replacement = await ready.future;
      if (replacement != null &&
          !replacement.isCurrent &&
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

  Future<Map<Object?, Object?>?> runDiagnostics() async {
    if (!_isAndroid) return null;
    final raw = await _invoke<Object?>('runDiagnostics');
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
    final prevGen = generation;
    if (next.generation < prevGen) return;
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
  }

  void _publishEpoch(int next, {bool initialize = false}) {
    final old = _epoch;
    _epoch = NetworkEpoch(next);
    old.retire(next);
    ConnectModeResolver.instance.invalidate();
    if (initialize) {
      AuthRateLimiter.instance.initializeNetworkGeneration(next);
    } else {
      AuthOperationCoordinator.instance.onNetworkChanged(next);
    }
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
    snapshot.value = null;
  }
}
