import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/auth/auth_recovery_state_store.dart';
import '../../core/auth/background_auth_run.dart';
import '../../core/auth/background_session_gate.dart';
import '../../core/logging/app_logger.dart';
import '../../core/notification/background_task_service.dart';
import 'second_classroom_rapid_service.dart';
import 'second_classroom_subscription_service.dart';

const secondClassroomRecruitingMonitor = 'secondClassroomRecruitingMonitor';

const autoEnrollmentTask = enrollmentWork;

class SecondClassroomBackground {
  SecondClassroomBackground._({
    BackgroundSessionGate? gate,
    Future<SecondClassroomMonitorResult> Function()? check,
    Duration budget = const Duration(seconds: 60),
    Duration hardStopGrace = BackgroundAuthRun.defaultHardStopGrace,
  }) : _injectedGate = gate,
       _check = check ?? _defaultCheck,
       _monitorBudget = budget,
       _graceAfterBudget = hardStopGrace;
  static final instance = SecondClassroomBackground._();

  @visibleForTesting
  static SecondClassroomBackground debugNew({
    BackgroundSessionGate? gate,
    Future<SecondClassroomMonitorResult> Function()? check,
    Duration budget = const Duration(seconds: 60),
    Duration hardStopGrace = BackgroundAuthRun.defaultHardStopGrace,
  }) => SecondClassroomBackground._(
    gate: gate,
    check: check,
    budget: budget,
    hardStopGrace: hardStopGrace,
  );

  final BackgroundSessionGate? _injectedGate;
  final Future<SecondClassroomMonitorResult> Function() _check;
  final Duration _monitorBudget;
  final Duration _graceAfterBudget;

  final _auto = SecondClassroomRapidService.instance;
  Timer? _timer;
  bool _bound = false;
  bool _foreground = false;
  int _revision = 0;

  void bindSettings() {
    if (_bound) return;
    _bound = true;
    SecondClassroomSubscriptionService.instance.addListener(_changed);
    if (_foreground || BackgroundSessionGate.instance.isForegroundHost) {
      resume();
    }
  }

  void pause() {
    _foreground = false;
    _timer?.cancel();
  }

  void resume() {
    _foreground = true;
    if (_bound) unawaited(_refresh(++_revision));
  }

  void _changed() => unawaited(_refresh(++_revision, reset: true));

  Future<void> _refresh(int revision, {bool reset = false}) async {
    _timer?.cancel();
    try {
      if (reset) await _auto.cancelScheduled();
      if (revision != _revision || !await _auto.enabled()) return;
      if (revision != _revision) return;
      if (!_foreground) {
        await _auto.scheduleRecovery();
        return;
      }
      await _auto.check();
    } catch (error, stack) {
      AppLogger.instance.storage(
        LogLevel.warn,
        '自动报名调度失败',
        error: error,
        stackTrace: stack,
      );
    }
    if (_foreground && revision == _revision) {
      final delay = _auto.next?.difference(DateTime.now());
      _timer = Timer(
        delay == null || delay.isNegative ? const Duration(minutes: 1) : delay,
        resume,
      );
    }
  }

  Future<bool> runAutoTask() async {
    if (!await _auto.enabled()) return true;
    final run = await BackgroundAuthRun.execute<void>(
      gate: BackgroundSessionGate.instance,
      budget: _monitorBudget,
      hardStopGrace: _graceAfterBudget,
      label: '命中自动报名',
      pinDomains: const {AuthRecoveryDomain.cas},
      body: (_) => _auto.check(),
    );
    if (!run.claimed &&
        await BackgroundSessionGate.instance.isForegroundActive()) {
      return true;
    }
    return run.claimed &&
        !run.timedOut &&
        (_auto.next != null || !await _auto.enabled());
  }

  static Future<SecondClassroomMonitorResult> _defaultCheck() async {
    final service = SecondClassroomRapidService.instance;
    if (await service.enabled()) await service.check();
    return SecondClassroomSubscriptionService.instance.checkRecruitingMatches(
      automatic: true,
    );
  }

  /// 监控入口：WorkManager isolate 与主引擎前台（resumed 兜底）共用。
  Future<bool> runMonitor() async {
    try {
      final gate = _injectedGate ?? BackgroundSessionGate.instance;
      // 前台宿主自己就是心跳发布者，不向门申领；只有后台 isolate 需要让位。
      if (gate.isForegroundHost) {
        await _checkAndLog();
        return true;
      }
      final run = await BackgroundAuthRun.execute<void>(
        gate: gate,
        budget: _monitorBudget,
        hardStopGrace: _graceAfterBudget,
        label: '第二课堂后台监控',
        pinDomains: _injectedGate == null
            ? const {AuthRecoveryDomain.cas}
            : const {},
        body: (_) => _checkAndLog(),
      );
      if (!run.claimed) {
        AppLogger.instance.storage(LogLevel.info, '第二课堂后台监控：前台在用或申领被占用，本轮跳过');
      } else if (run.timedOut) {
        AppLogger.instance.storage(LogLevel.warn, '第二课堂后台监控：预算耗尽，放弃本轮');
        return false;
      }
      return true;
    } catch (error, stackTrace) {
      AppLogger.instance.storage(
        LogLevel.warn,
        '第二课堂后台监控失败',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  Future<void> _checkAndLog() async {
    final result = await _check();
    if (result.notificationCount > 0) {
      AppLogger.instance.storage(
        LogLevel.info,
        '第二课堂后台监控发现 ${result.notificationCount} 个同名招募活动',
      );
    }
  }

  /// 注册共享每小时维护任务；网络与认证由具体操作检查。
  Future<void> ensureScheduled() async {
    await BackgroundTaskService.instance.ensureMaintenanceScheduled();
  }
}
