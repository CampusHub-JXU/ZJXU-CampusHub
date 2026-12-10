import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../core/auth/auth_recovery_state_store.dart';
import '../core/auth/automatic_login.dart';
import '../core/auth/connect_mode_resolver.dart';
import '../core/auth/unified_auth.dart';
import '../core/auth/zhengfang_auth.dart';
import '../core/async/run_isolated.dart';
import '../core/logging/app_logger.dart';
import '../core/network/campus_network_controller.dart';
import '../core/notice/notice_sync_service.dart';
import '../core/update/mandatory_update_controller.dart';
import '../features/campus_card/campus_card_service.dart';
import '../features/dorm_electricity/dorm_electricity_background.dart';
import '../features/dorm_electricity/dorm_electricity_service.dart';
import '../features/exam/exam_service.dart';
import '../features/grades/grades_service.dart';
import '../features/schedule/schedule_service.dart';
import '../features/second_classroom/second_classroom_background.dart';
import 'app_bootstrap_controller.dart';
import 'background_task_dispatcher.dart';

/// 主引擎前台刷新入口。业务服务负责 owner/epoch 校验、去重、TTL 与成功落盘。
/// 后台只暂停此调度，不注册 WorkManager，也不启动后台登录。
class CampusRefreshCoordinator {
  CampusRefreshCoordinator({
    this.pollInterval = const Duration(minutes: 1),
    this._refresh,
    this._ready,
  });

  static final instance = CampusRefreshCoordinator();

  final Duration pollInterval;
  final Future<void> Function()? _refresh;
  final bool Function()? _ready;
  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _network;
  bool _started = false;
  bool _foreground = true;
  bool _online = true;
  int? _nativeGeneration;
  bool _queued = false;
  Future<void>? _running;
  bool _lifecycleChecksPending = true;

  void start() {
    if (_started) return;
    _started = true;
    AppBootstrapController.instance.navigationReady.addListener(requestRefresh);
    ZhengfangAuth.instance.addListener(requestRefresh);
    UnifiedAuthService.instance.addListener(requestRefresh);
    if (Platform.isAndroid) {
      CampusNetworkController.instance.snapshot.addListener(
        _updateNativeConnectivity,
      );
      _updateNativeConnectivity();
    } else {
      _network = Connectivity().onConnectivityChanged.listen(
        (states) {
          _online = states.any((state) => state != ConnectivityResult.none);
          if (_online) requestRefresh();
        },
        onError: (Object error) {
          AppLogger.instance.network(LogLevel.warn, '前台刷新网络监听失败', error: error);
        },
      );
    }
    _startTimer();
    requestRefresh();
  }

  void _updateNativeConnectivity() {
    final snapshot = CampusNetworkController.instance.snapshot.value;
    if (snapshot == null || snapshot.generation == _nativeGeneration) return;
    _nativeGeneration = snapshot.generation;
    _online = snapshot.hasPhysicalNetwork;
    if (_online) requestRefresh();
  }

  void _startTimer() {
    _timer?.cancel();
    if (_started && _foreground) {
      _timer = Timer.periodic(pollInterval, (_) => requestRefresh());
    }
  }

  void setForeground(bool foreground) {
    if (foreground && !_foreground) ConnectModeResolver.instance.invalidate();
    _foreground = foreground;
    AutomaticLoginService.instance.setForeground(foreground);
    _startTimer();
    if (foreground) {
      _lifecycleChecksPending = true;
      requestRefresh();
    }
  }

  bool get _canRefresh =>
      _foreground &&
      !MandatoryUpdateController.instance.isBlocked &&
      (_ready?.call() ?? AppBootstrapController.instance.navigationReady.value);

  /// 登录成功发生在刷新期间时排下一轮；同一轮内各资源错误相互隔离。
  void requestRefresh() {
    if (!_canRefresh) return;
    if (_running != null) {
      _queued = true;
      return;
    }
    unawaited(refreshNow());
  }

  /// Await the automatic round. Manual actions use the relevant service.
  Future<void> refreshNow() {
    if (!_canRefresh) return Future.value();
    final pending = _running;
    if (pending != null) return pending;
    late final Future<void> future;
    future = _run().whenComplete(() {
      if (!identical(_running, future)) return;
      _running = null;
      if (_queued) {
        _queued = false;
        requestRefresh();
      }
    });
    return _running = future;
  }

  Future<void> _run() async {
    if (_refresh != null) return _refresh();
    final lifecycleChecks = _lifecycleChecksPending;
    _lifecycleChecksPending = false;
    final casReady = _online && !UnifiedAuthService.instance.isLoggedIn
        ? _restoreSession('统一认证恢复', AuthRecoveryDomain.cas)
        : Future<void>.value();
    await Future.wait([
      if (_online) _runAcademicRefreshes(),
      _isolate('校园卡刷新', () async {
        await casReady;
        if (_canUseNetwork &&
            UnifiedAuthService.instance.isLoggedIn &&
            CampusCardService.instance.isStale) {
          await CampusCardService.instance.fetchBalance(scheduled: true);
        }
      }),
      runForegroundBackgroundChecks(
        reloadNoticeState: lifecycleChecks ? null : () async {},
        runSecondClassroomMonitor: () async {
          if (_canUseNetwork) {
            await SecondClassroomBackground.instance.runMonitor();
          }
        },
        syncNotice: () async {
          if (!_canUseNetwork) return;
          await NoticeSyncService.instance.sync(
            trigger: NoticeSyncTrigger.foregroundAuto,
          );
        },
        checkDormElectricity: () async {
          await casReady;
          if (!_canRefresh || !UnifiedAuthService.instance.isLoggedIn) return;
          final service = DormElectricityService.instance;
          if (!await service.hasRoomConfig() || !_canRefresh) return;
          final wasFresh = service.hasFreshCache;
          if (_canUseNetwork) await service.fetchElectricity();
          if (_canRefresh &&
              (lifecycleChecks || !wasFresh && service.hasFreshCache)) {
            await DormElectricityBackground.instance.foregroundCheck(
              refreshBalance: false,
            );
          }
        },
      ),
    ]);
  }

  bool get _canUseNetwork => _canRefresh && _online;

  Future<void> _runAcademicRefreshes() async {
    final auth = ZhengfangAuth.instance;
    if (!auth.isLoggedIn) {
      await _restoreSession('教务恢复', AuthRecoveryDomain.academic);
    }
    final owner = auth.verifiedStudentId;
    if (!_canUseNetwork || owner == null) return;
    await Future.wait([
      _isolate('课表刷新', () async {
        await ScheduleService.instance.refreshCurrentSchedule();
      }),
      if (GradesService.instance.isStale)
        _isolate('成绩刷新', () async {
          await GradesService.instance.fetchGrades(owner, scheduled: true);
        }),
      if (ExamService.instance.isStale)
        _isolate('考试刷新', () async {
          await ExamService.instance.fetchExams(
            studentId: owner,
            scheduled: true,
          );
        }),
    ]);
  }

  Future<void> _restoreSession(String label, AuthRecoveryDomain domain) =>
      _isolate(label, () async {
        await AutomaticLoginService.instance.attempt(domain);
      });

  Future<void> _isolate(String label, Future<void> Function() action) =>
      runIsolated(
        label,
        action,
        category: LogCategory.network,
        message: (label) => '$label未完成',
      );

  @visibleForTesting
  void dispose() {
    _started = false;
    _foreground = false;
    _timer?.cancel();
    unawaited(_network?.cancel());
    CampusNetworkController.instance.snapshot.removeListener(
      _updateNativeConnectivity,
    );
    _nativeGeneration = null;
    AppBootstrapController.instance.navigationReady.removeListener(
      requestRefresh,
    );
    ZhengfangAuth.instance.removeListener(requestRefresh);
    UnifiedAuthService.instance.removeListener(requestRefresh);
  }
}
