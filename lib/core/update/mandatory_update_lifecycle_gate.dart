import 'dart:async';

import 'package:flutter/foundation.dart';

import 'mandatory_update_controller.dart';

/// 强制更新与正常应用服务 / 后台调度的生命周期协调闸门。
///
/// 职责：
/// 1. 正常业务服务（网络直连监听、通知、日历同步、WorkManager 注册等）幂等
///    只启动一次；冷启动命中强更后，若稍后策略回滚放行，监听到 `blocked`
///    翻为 `false` 会补齐一次正常服务启动。
/// 2. 任意时刻命中强更时取消周期性后台任务，防止旧版本在后台继续请求。
/// 3. 前台恢复时先完成强更评估，再决定是否执行 `BackgroundSessionGate`、
///    Cookie 重载与会话恢复，杜绝先发包后拦截。
class MandatoryUpdateLifecycleGate {
  MandatoryUpdateLifecycleGate({
    required this.controller,
    required this.startNormalServices,
    required this.suspendBackgroundTasks,
    this.onError,
  });

  final MandatoryUpdateController controller;
  final Future<void> Function() startNormalServices;
  final Future<void> Function() suspendBackgroundTasks;
  final void Function(Object error, StackTrace stackTrace)? onError;

  bool _attached = false;
  bool _normalServicesStarted = false;
  Future<void>? _startingServices;
  VoidCallback? _blockedListener;

  @visibleForTesting
  bool get normalServicesStarted => _normalServicesStarted;

  void attach() {
    if (_attached) return;
    _attached = true;
    _blockedListener = () {
      if (controller.isBlocked) {
        unawaited(_suspendSafely());
      } else {
        unawaited(startNormalServicesIfAllowed());
      }
    };
    controller.blocked.addListener(_blockedListener!);
  }

  /// 确保在当前处于允许状态时启动一次正常应用服务（跨重入/重试严格幂等）。
  Future<void> startNormalServicesIfAllowed() async {
    if (controller.isBlocked) {
      await _suspendSafely();
      return;
    }
    if (_normalServicesStarted) return;
    final inFlight = _startingServices;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final future = _runStartServices();
    _startingServices = future;
    try {
      await future;
    } finally {
      if (identical(_startingServices, future)) {
        _startingServices = null;
      }
    }
  }

  /// 回到前台时的入口：必须先评估强更策略，未命中才执行会话对账与前台刷新。
  Future<bool> handleAppResumed({
    required int generation,
    required int Function() currentGeneration,
    required Future<void> Function() onAllowedForegroundWork,
  }) async {
    final blocked = await controller.ensureEvaluatedBeforeNetwork();
    if (generation != currentGeneration()) return blocked;
    if (blocked) {
      await _suspendSafely();
      return true;
    }
    await startNormalServicesIfAllowed();
    if (controller.isBlocked) return true;
    if (generation != currentGeneration()) return false;
    await onAllowedForegroundWork();
    return false;
  }

  Future<void> _runStartServices() async {
    if (controller.isBlocked || _normalServicesStarted) return;
    await startNormalServices();
    _normalServicesStarted = true;
    if (controller.isBlocked) await _suspendSafely();
  }

  Future<void> _suspendSafely() async {
    try {
      await suspendBackgroundTasks();
    } catch (error, stackTrace) {
      onError?.call(error, stackTrace);
    }
  }

  void dispose() {
    if (!_attached) return;
    _attached = false;
    final listener = _blockedListener;
    _blockedListener = null;
    if (listener != null) {
      controller.blocked.removeListener(listener);
    }
  }
}
