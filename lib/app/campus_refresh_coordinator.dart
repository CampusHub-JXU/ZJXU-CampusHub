import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/auth/auth_recovery_state_store.dart';
import '../core/auth/automatic_login.dart';
import '../core/auth/connect_mode_resolver.dart';
import '../core/auth/session_continuity_coordinator.dart';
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

/// 刷新触发来源：决定在途轮次收到新请求时的合并策略。
///
/// - [manual]：用户显式动作（页面刷新 / 重试）。在途轮次结束后必须再跑一轮，
///   保证用户看到的是动作之后的新数据；
/// - [lifecycle]：启动、前后台切换、网络可用代际与身份变化。同样排一轮追加，
///   因为身份 / 网络变化后的数据与在途轮次的结果不同；
/// - [periodic]：前台周期计时器。在途即为最新，只合并，不排追加轮次，
///   避免慢轮次引发无限追跑。
enum RefreshTrigger { manual, lifecycle, periodic }

/// 主引擎前台刷新入口。业务服务负责 owner/epoch 校验、去重、TTL 与成功落盘。
/// 后台只暂停此调度，不注册 WorkManager，也不启动后台登录。
///
/// 刷新契约（Phase 4）：
/// - 所有触发源共享同一单飞轮次：并发页面刷新与周期计时器只发一次网络；
/// - 优先级：manual / lifecycle 在途时恰好排一轮追加，periodic 只合并；
/// - 退到后台立即取消计时器，追加轮次在 [_canRefresh] 处丢弃；
/// - 任何刷新失败、超时、切网或退避只影响本轮状态，绝不清理业务服务仍可用的
///   旧快照与上次成功时间（保留语义由各服务缓存层负责）。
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
  bool _started = false;
  bool _foreground = true;
  bool get _online =>
      CampusNetworkController.instance.usableEpoch.value?.isCurrent == true;
  bool _queued = false;
  Future<void>? _running;
  bool _lifecycleChecksPending = true;

  void start() {
    if (_started) return;
    _started = true;
    AppBootstrapController.instance.navigationReady.addListener(
      _onLifecycleTrigger,
    );
    ZhengfangAuth.instance.addListener(_onLifecycleTrigger);
    UnifiedAuthService.instance.addListener(_onLifecycleTrigger);
    final network = CampusNetworkController.instance;
    network.usableEpoch.addListener(_onUsableEpochChanged);
    unawaited(_isolate('前台刷新网络初始化', network.start));
    _startTimer();
    requestRefresh(trigger: RefreshTrigger.lifecycle);
  }

  void _onLifecycleTrigger() =>
      requestRefresh(trigger: RefreshTrigger.lifecycle);

  void _onUsableEpochChanged() {
    if (_online) {
      SessionContinuityCoordinator.instance.invalidateThrottle();
      requestRefresh(trigger: RefreshTrigger.lifecycle);
    }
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
    SessionContinuityCoordinator.instance.setForeground(foreground);
    _startTimer();
    if (foreground) {
      _lifecycleChecksPending = true;
      requestRefresh(trigger: RefreshTrigger.lifecycle);
    }
  }

  bool get _canRefresh =>
      _foreground &&
      !MandatoryUpdateController.instance.isBlocked &&
      (_ready?.call() ?? AppBootstrapController.instance.navigationReady.value);

  /// 登录成功发生在刷新期间时排下一轮；同一轮内各资源错误相互隔离。
  ///
  /// 在途轮次收到 [RefreshTrigger.periodic] 只合并；[RefreshTrigger.manual]
  /// 与 [RefreshTrigger.lifecycle] 恰好排一轮追加（多次合并为一次）。
  void requestRefresh({RefreshTrigger trigger = RefreshTrigger.periodic}) {
    if (!_canRefresh) return;
    if (_running != null) {
      if (trigger != RefreshTrigger.periodic) _queued = true;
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
    final continuity = _online
        ? _isolate('会话续期巡检', SessionContinuityCoordinator.instance.checkDue)
        : Future<void>.value();
    final casReady = _online && !UnifiedAuthService.instance.isLoggedIn
        ? _restoreSession('统一认证恢复', AuthRecoveryDomain.cas)
        : Future<void>.value();
    await Future.wait([
      continuity,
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
    CampusNetworkController.instance.usableEpoch.removeListener(
      _onUsableEpochChanged,
    );
    AppBootstrapController.instance.navigationReady.removeListener(
      _onLifecycleTrigger,
    );
    ZhengfangAuth.instance.removeListener(_onLifecycleTrigger);
    UnifiedAuthService.instance.removeListener(_onLifecycleTrigger);
  }
}
