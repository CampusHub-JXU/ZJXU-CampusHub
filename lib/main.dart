import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/app_action_dispatcher.dart';
import 'app/app_bootstrap_controller.dart';
import 'app/background_task_dispatcher.dart';
import 'app/calendar_sync_coordinator.dart';
import 'app/campus_refresh_coordinator.dart';
import 'app/campus_widget_background.dart';
import 'app/course_reminder_coordinator.dart';
import 'app/routes.dart';
import 'app/theme.dart';
import 'core/academic/schedule_model.dart';
import 'core/auth/auth_expiry_notifier.dart';
import 'core/auth/auth_session_persistence.dart';
import 'core/auth/background_session_gate.dart';
import 'core/auth/credential_store.dart';
import 'core/auth/session_continuity_coordinator.dart';
import 'core/auth/unified_auth.dart';
import 'core/auth/zhengfang_auth.dart';
import 'core/calendar/calendar_reminder_settings.dart';
import 'core/deep_link/campus_deep_link_service.dart';
import 'core/logging/app_logger.dart';
import 'core/notice/notice_sync_service.dart';
import 'core/network/campus_network_controller.dart';
import 'core/network/dio_client.dart';
import 'core/network/webview_direct_route.dart';
import 'core/theme/app_preferences_controller.dart';
import 'core/theme/glass_refraction.dart';
import 'core/notification/app_notification_service.dart';
import 'core/notification/background_task_service.dart';
import 'core/notification/feature_notification_inbox.dart';
import 'core/shortcut/app_shortcut_service.dart';
import 'core/telemetry/dau_telemetry_service.dart';
import 'core/update/apk_update_controller.dart';
import 'core/update/mandatory_update_controller.dart';
import 'core/update/mandatory_update_lifecycle_gate.dart';
import 'features/dorm_electricity/dorm_electricity_background.dart';
import 'features/second_classroom/second_classroom_background.dart';
import 'features/schedule/schedule_service.dart';
import 'features/second_classroom/second_classroom_subscription_service.dart';
import 'features/second_classroom/second_classroom_rapid_service.dart';
import 'features/home/widget/campus_widget_sync.dart';
import 'features/update/mandatory_update_page.dart';
import 'features/update/startup_recovery_page.dart';

/// 二课堂课表冲突检查的课程来源（组合层接线）：从 ScheduleService 当前
/// 快照读课表，前台与 WorkManager isolate 各自绑定一次。
Future<List<CourseEntry>> _loadSecondClassroomCourses() async {
  await ScheduleService.instance.restoreCache();
  return ScheduleService.instance.preferredSnapshot()?.courses ?? const [];
}

/// Release 构建下为 true；用编译期常量替代 kDebugMode，避免额外导入 foundation。
const bool _isProductBuild = bool.fromEnvironment('dart.vm.product');

void _handleNotificationPayload(String payload) {
  if (payload == 'grades') {
    appRouter.goNamed('grades');
    return;
  }
  if (payload == 'dorm-electricity') {
    appRouter.goNamed('dorm-electricity');
    return;
  }
  if (payload == NoticeSyncService.aggregatePayload) {
    appRouter.goNamed('notification-center');
    return;
  }

  final uri = Uri.tryParse(payload);
  if (uri == null) return;
  if (uri.path == 'second-classroom') {
    final id = uri.queryParameters['id']?.trim();
    appRouter.goNamed(
      'second-classroom',
      queryParameters: id == null || id.isEmpty
          ? const <String, String>{}
          : {'id': id},
    );
  }
}

/// 生命周期代际：每次生命周期状态变化递增。`_onAppResumed` 在等待异步对账期间
/// 应用可能又退到后台；旧任务醒来时代际已变，必须放弃，不得再启动前台工作。
int _lifecycleGeneration = 0;

bool _preUiNetworkStarted = false;

void _ensurePreUiNetworkStarted() {
  if (_preUiNetworkStarted) return;
  _preUiNetworkStarted = true;
  unawaited(CampusNetworkController.instance.start());
  // 全局 WebView 直连：与 Dart 的 ignoreSystemProxy 保持一致（默认开启），
  // 即使系统开了代理，本 App 的 WebView 也直连。
  WebViewDirectRoute.instance.startGlobal();
}

Future<void> _startNormalAppServices() async {
  _ensurePreUiNetworkStarted();
  // 课表系统日历同步：仅主引擎前台协调器，监听必须早于暖启动数据变化，
  // 以便身份/课表恢复后立即评估；不注册后台引擎、不触发自动登录。
  // 先恢复持久化的提醒提前量，保证首轮投影即用用户选择的值（默认 20）。
  await CalendarReminderSettings.instance.load();
  await DauTelemetryService.instance.init();
  unawaited(DauTelemetryService.instance.reportIfNeeded());
  CalendarSyncCoordinator.instance.start();
  CourseReminderCoordinator.instance.start();
  SecondClassroomSubscriptionService.courseLoader = _loadSecondClassroomCourses;
  AuthExpiryNotifier.instance.start();
  CampusRefreshCoordinator.instance.start();
  // 寝室电费身份对账：仅主引擎前台安装统一认证监听，登出 / 换号 /
  // 同号重登时串行取消残留的每日提醒与周期任务；监听同样早于认证暖
  // 启动。不注册后台引擎、不在 WorkManager isolate 调用。
  DormElectricityBackground.instance.start();
  unawaited(
    AppShortcutService.instance.initialize(
      navigationReady: AppBootstrapController.instance.navigationReady,
      navigateToNamedRoute: appRouter.pushNamed,
    ),
  );
  unawaited(
    AppShortcutService.instance.syncDynamicShortcuts(
      AppShortcutService.defaultDynamicShortcuts,
    ),
  );
  unawaited(
    CampusDeepLinkService.instance.initialize(
      navigationReady: AppBootstrapController.instance.navigationReady,
      dispatch: AppActionDispatcher.dispatch,
    ),
  );
  // 桌面组件：订阅全局状态变化 + 启动时推一次缓存快照（PRD §14）。
  CampusWidgetSync.instance.start();
  unawaited(CampusWidgetSync.instance.syncNow());
  unawaited(AppNotificationService.instance.initialize());
  unawaited(FeatureNotificationInbox.instance.load());
  AppNotificationService.instance.onTap = (payload) {
    _handleNotificationPayload(payload);
  };
  // Handle cold-start from notification tap.
  final pending = AppNotificationService.instance.pendingPayload;
  if (pending != null) {
    AppNotificationService.instance.clearPendingPayload();
    _handleNotificationPayload(pending);
  }
  AppBootstrapController.instance.scheduleWarmUpAfterFirstFrame();

  // 初始化失败时 helper 降级返回 false，不会在未初始化的 WorkManager
  // 上继续注册，也不会向上抛出破坏启动；各 feature 注册项内部逐项
  // 隔离异常。
  await initializeAndScheduleBackgroundTasks(
    initialize: () => BackgroundTaskService.instance.initialize(
      callbackDispatcher: appBackgroundTaskDispatcher,
    ),
  );
  SecondClassroomBackground.instance.bindSettings();
  unawaited(AppLogger.instance.recordStartupStage('normal_services_ready'));
}

Future<void> _suspendBackgroundTasksForMandatoryUpdate() async {
  SecondClassroomBackground.instance.pause();
  await SecondClassroomRapidService.instance.cancelScheduled();
  await BackgroundTaskService.instance.cancelTask(
    campusBackgroundMaintenanceTask,
  );
}

final MandatoryUpdateLifecycleGate _mandatoryUpdateGate =
    MandatoryUpdateLifecycleGate(
      controller: MandatoryUpdateController.instance,
      startNormalServices: _startNormalAppServices,
      suspendBackgroundTasks: _suspendBackgroundTasksForMandatoryUpdate,
      onError: (error, stackTrace) {
        AppLogger.instance.log(
          LogLevel.warn,
          LogCategory.general,
          '强制更新取消后台调度失败',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );

/// 回到前台：先评估强制更新策略；允许运行后才向后台会话恢复让位并启动前台刷新。
Future<void> _onAppResumed(int generation) async {
  await _mandatoryUpdateGate.handleAppResumed(
    generation: generation,
    currentGeneration: () => _lifecycleGeneration,
    onAllowedForegroundWork: () async {
      try {
        final change = await BackgroundSessionGate.instance.enterForeground();
        if (change != null) {
          final auth = UnifiedAuthService.instance;
          switch (change.kind) {
            case BackgroundSessionChangeKind.refreshed:
              await DioClient.instance.reloadPersistedCookies();
              await auth.restoreSession(clearIfInactive: true);
              await ZhengfangAuth.instance.restoreSession(
                clearIfInactive: true,
              );
              await reloadBackgroundWidgetCaches();
            case BackgroundSessionChangeKind.committed:
              // 后台已重登并把 Cookie 写盘：丢弃前台过期的内存镜像，重读磁盘，
              // 再把新 Cookie 同步进 WebView。
              await DioClient.instance.reloadPersistedCookies();
              await auth.restoreSession();
              await ZhengfangAuth.instance.restoreSession(
                clearIfInactive: true,
              );
              await reloadBackgroundWidgetCaches();
            case BackgroundSessionChangeKind.revoked:
              // 后台探测到服务端会话过期并持久登出、且未能重登：前台内存身份对账，
              // 随后由前台刷新协调器按既有逻辑（opt-in / 冷却）自动恢复。
              // 记录可能迟到：只在前台当前账号与持久 epoch 仍是被撤销的那一个时
              // 才登出，否则用户已在此期间重新登录，不得踢掉新会话。
              if (auth.isLoggedIn) {
                final currentEpoch = await AuthSessionPersistence.instance
                    .readEpoch(CredentialSessionDomain.unified);
                if (change.revokedStillApplies(
                  currentAccount: auth.currentAccount,
                  currentEpoch: currentEpoch,
                )) {
                  await auth.markLoggedOut();
                  SessionContinuityCoordinator.instance.noteUnifiedExpiry(
                    account: change.account,
                  );
                }
              }
          }
        }
      } catch (error, stackTrace) {
        AppLogger.instance.auth(
          LogLevel.warn,
          '回到前台时对账后台会话变更失败',
          error: error,
          stackTrace: stackTrace,
        );
      }
      if (generation != _lifecycleGeneration) return;
      SecondClassroomBackground.instance.resume();
      CampusRefreshCoordinator.instance.setForeground(true);
      CalendarSyncCoordinator.instance.onAppResumed();
      CourseReminderCoordinator.instance.onAppResumed();
      CampusWidgetSync.instance.requestSync();
      unawaited(DauTelemetryService.instance.reportIfNeeded());
    },
  );
}

bool _diagnosticObserversInstalled = false;

void _installDiagnosticObservers() {
  if (_diagnosticObserversInstalled) return;
  _diagnosticObserversInstalled = true;

  var lastPhase = AppBootstrapController.instance.phase.value;
  AppBootstrapController.instance.phase.addListener(() {
    final nextPhase = AppBootstrapController.instance.phase.value;
    if (nextPhase == lastPhase) return;
    lastPhase = nextPhase;
    unawaited(
      AppLogger.instance.recordStartupStage('warmup_${nextPhase.name}'),
    );
  });

  final casAuth = UnifiedAuthService.instance;
  var lastCasLoggedIn = casAuth.isLoggedIn;
  var lastCasRevision = casAuth.sessionRevision;
  casAuth.addListener(() {
    final loggedIn = casAuth.isLoggedIn;
    final revision = casAuth.sessionRevision;
    if (loggedIn == lastCasLoggedIn && revision == lastCasRevision) return;
    lastCasLoggedIn = loggedIn;
    lastCasRevision = revision;
    AppLogger.instance.recordAuthTransition(
      domain: 'cas',
      state: loggedIn ? 'logged_in' : 'logged_out',
      revision: revision,
      triggerSource: 'unified_auth',
      networkGeneration: CampusNetworkController.instance.generation,
    );
  });

  final zfAuth = ZhengfangAuth.instance;
  var lastZfLoggedIn = zfAuth.isLoggedIn;
  var lastZfRevision = zfAuth.sessionRevision;
  zfAuth.addListener(() {
    final loggedIn = zfAuth.isLoggedIn;
    final revision = zfAuth.sessionRevision;
    if (loggedIn == lastZfLoggedIn && revision == lastZfRevision) return;
    lastZfLoggedIn = loggedIn;
    lastZfRevision = revision;
    AppLogger.instance.recordAuthTransition(
      domain: 'academic',
      state: loggedIn ? 'logged_in' : 'logged_out',
      revision: revision,
      triggerSource: 'zhengfang_auth',
      networkGeneration: CampusNetworkController.instance.generation,
    );
  });

  var lastNetGeneration = CampusNetworkController.instance.generation;
  CampusNetworkController.instance.snapshot.addListener(() {
    final snap = CampusNetworkController.instance.snapshot.value;
    if (snap == null || snap.generation == lastNetGeneration) return;
    lastNetGeneration = snap.generation;
    AppLogger.instance.recordMinimalEvent(
      'network_change',
      networkGeneration: snap.generation,
      status: snap.validated ? 'validated' : 'unvalidated',
    );
  });
}

Future<void> _initializeForegroundApp() async {
  await AppLogger.instance.init();
  unawaited(AppLogger.instance.recordStartupStage('mandatory_update_checked'));
  _installDiagnosticObservers();
  unawaited(AppLogger.instance.recordStartupStage('logger_ready'));
  unawaited(AppLogger.instance.collectAndRecordExitInfo());
  // 冷启动先建立前台心跳与变更基线，让后台会话恢复及时让位。
  await BackgroundSessionGate.instance.enterForeground(coldStart: true);
  unawaited(AppLogger.instance.recordStartupStage('session_gate_ready'));
  await AppBootstrapController.instance.prepareForFirstFrame();
  unawaited(AppLogger.instance.recordStartupStage('first_frame_prepared'));

  unawaited(LiquidGlass.preload());
}

@visibleForTesting
Future<bool> startForegroundApp({
  required MandatoryUpdateController mandatory,
  required Future<void> Function() initialize,
  required VoidCallback onBlocked,
  required VoidCallback showApp,
  void Function(Widget) mountRecovery = runApp,
}) async {
  final failed = ValueNotifier(false);
  final prefs = AppPreferencesController.instance.state;
  mountRecovery(
    MaterialApp(
      theme: AppTheme.lightThemeFor(prefs.seedColor),
      darkTheme: AppTheme.darkThemeFor(
        prefs.seedColor,
        pureBlack: prefs.pureBlack,
      ),
      themeMode: prefs.materialThemeMode,
      themeAnimationDuration: Duration.zero,
      debugShowCheckedModeBanner: false,
      home: ValueListenableBuilder<bool>(
        valueListenable: failed,
        builder: (context, failed, child) =>
            failed ? const StartupRecoveryPage(failed: true) : child!,
        child: ValueListenableBuilder<bool>(
          valueListenable: mandatory.blocked,
          builder: (context, blocked, child) => blocked
              ? MandatoryUpdatePage(mandatoryController: mandatory)
              : const StartupRecoveryPage(failed: false),
        ),
      ),
    ),
  );

  Completer<void>? unblocked;
  void onPolicyChanged() {
    if (mandatory.isBlocked) {
      onBlocked();
    } else {
      unblocked?.complete();
      unblocked = null;
    }
  }

  final lifecycle = AppLifecycleListener(
    onResume: () {
      if (mandatory.isBlocked) {
        unawaited(mandatory.ensureEvaluatedBeforeNetwork());
      }
    },
  );
  mandatory.blocked.addListener(onPolicyChanged);
  try {
    if (mandatory.isBlocked) onPolicyChanged();
    await mandatory.ensureEvaluatedBeforeNetwork();
    while (mandatory.isBlocked) {
      await (unblocked ??= Completer<void>()).future;
    }
    await initialize();
    while (mandatory.isBlocked) {
      await (unblocked ??= Completer<void>()).future;
    }
    showApp();
    return true;
  } catch (error, stackTrace) {
    failed.value = true;
    AppLogger.instance.log(
      LogLevel.error,
      LogCategory.general,
      '主应用启动失败',
      error: error,
      stackTrace: stackTrace,
      force: true,
      failureStage: 'foreground_startup',
    );
    return false;
  } finally {
    mandatory.blocked.removeListener(onPolicyChanged);
    lifecycle.dispose();
  }
}

Future<void> main() async {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = (details) {
        AppLogger.instance.ui(
          LogLevel.error,
          // Debug 下带上完整诊断树：toDiagnosticsNode().toStringDeep() 含
          // informationCollector 输出（「The relevant error-causing widget was:
          // <file:line>」），定位布局/构建期断言必须靠它；details.toString()
          // 在该 Flutter 版本不含这一段（Release 保持精简）。
          _isProductBuild
              ? 'Flutter 框架异常'
              : 'Flutter 框架异常 | ${details.toDiagnosticsNode().toStringDeep()}',
          error: details.exception,
          stackTrace: details.stack,
          force: true,
          triggerSource: 'uncaught_flutter_error',
          failureStage: 'flutter_framework',
          exceptionType: details.exception.runtimeType.toString(),
        );
        FlutterError.presentError(details);
      };

      PlatformDispatcher.instance.onError = (error, stackTrace) {
        AppLogger.instance.log(
          LogLevel.error,
          LogCategory.general,
          'PlatformDispatcher 未捕获异常',
          error: error,
          stackTrace: stackTrace,
          force: true,
          triggerSource: 'uncaught_platform_error',
          failureStage: 'platform_dispatcher',
          exceptionType: error.runtimeType.toString(),
        );
        return true;
      };

      unawaited(ApkUpdateController.instance.bootstrap());
      final started = await startForegroundApp(
        mandatory: MandatoryUpdateController.instance,
        initialize: _initializeForegroundApp,
        onBlocked: () =>
            unawaited(_mandatoryUpdateGate.startNormalServicesIfAllowed()),
        showApp: () {
          _ensurePreUiNetworkStarted();
          runApp(JXUCampusHubApp());
          unawaited(AppLogger.instance.recordStartupStage('run_app_started'));
        },
      );
      if (!started) return;

      // 接管启动页的强更监听，处理主应用运行期间的拦截和放行。
      _mandatoryUpdateGate.attach();
      final lifecycleListener = AppLifecycleListener(
        onStateChange: (state) {
          final generation = ++_lifecycleGeneration;
          if (state == AppLifecycleState.resumed) {
            AppLogger.instance.recordMinimalEvent('lifecycle_resumed');
            unawaited(_onAppResumed(generation));
          } else if (state == AppLifecycleState.inactive ||
              state == AppLifecycleState.paused ||
              state == AppLifecycleState.hidden ||
              state == AppLifecycleState.detached) {
            if (state != AppLifecycleState.detached) {
              // 退到后台/失焦：禁止启动新的日历写入（在途轮次在下一个 await
              // 边界失效）。
              CalendarSyncCoordinator.instance.onAppInactive();
              if (state != AppLifecycleState.inactive) {
                CampusRefreshCoordinator.instance.setForeground(false);
              }
              // 只有真正退到后台才放开后台会话恢复；inactive（通知栏 / 系统
              // 弹窗）期间应用仍可见，心跳继续。
              if (state != AppLifecycleState.inactive) {
                SecondClassroomBackground.instance.pause();
                unawaited(BackgroundSessionGate.instance.leaveForeground());
              }
            }
            if (state != AppLifecycleState.inactive) {
              AppLogger.instance.recordMinimalEvent(
                'lifecycle_${state.name}',
                flushImmediately: true,
              );
            }
          }
        },
      );
      // Keep listener alive for app lifetime.
      // ignore: unused_local_variable
      lifecycleListener;

      await _mandatoryUpdateGate.startNormalServicesIfAllowed();
      unawaited(
        AppLogger.instance.recordStartupStage('normal_services_started'),
      );
    },
    (error, stackTrace) {
      AppLogger.instance.log(
        LogLevel.error,
        LogCategory.general,
        'runZonedGuarded 未捕获异常',
        error: error,
        stackTrace: stackTrace,
        force: true,
        triggerSource: 'uncaught_zone_error',
        failureStage: 'run_zoned_guarded',
        exceptionType: error.runtimeType.toString(),
      );
    },
  );
}
