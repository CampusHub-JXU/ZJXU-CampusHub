import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/async/refresh_backoff.dart';
import '../core/auth/academic_auth_guard.dart';
import '../core/auth/auth_recovery_state_store.dart';
import '../core/auth/auth_session_persistence.dart';
import '../core/auth/background_auth_run.dart';
import '../core/auth/background_session_gate.dart';
import '../core/auth/credential_store.dart';
import '../core/auth/session_continuity_coordinator.dart';
import '../core/auth/unified_auth.dart';
import '../core/auth/zhengfang_auth.dart';
import '../core/logging/app_logger.dart';
import '../core/network/campus_network_controller.dart';
import '../core/network/dio_client.dart';
import '../core/notice/notice_sync_store.dart';
import '../core/notification/background_task_service.dart';
import '../features/dorm_electricity/dorm_electricity_background.dart';
import '../features/dorm_electricity/dorm_usage_background.dart';
import '../features/grades/grades_service.dart';
import '../features/notice/notice_background.dart';
import '../features/second_classroom/second_classroom_background.dart';
import 'campus_widget_background.dart';

enum BackgroundWorkStatus { success, degraded, failed, retry, skipped }

class BackgroundWorkResult {
  const BackgroundWorkResult(this.status, this.reason, {this.retry = false});

  final BackgroundWorkStatus status;
  final String reason;
  final bool retry;
}

/// One wakeup, independent resource deadlines and failure isolation. Successful
/// jobs do not repeat when WorkManager retries a failed sibling. Cache-only
/// alerts still run offline. Network jobs yield to the authenticated host.
class CampusBackgroundMaintenance {
  CampusBackgroundMaintenance({
    DateTime Function()? now,
    Future<bool> Function()? online,
    Future<bool> Function()? hostActive,
    Future<bool> Function()? secondClassroom,
    Future<bool> Function()? sessionContinuity,
    Future<bool> Function()? usage,
    Future<bool> Function()? electricity,
    Future<bool> Function()? notice,
    Future<bool> Function()? grades,
    Future<bool> Function()? widget,
  }) : _now = now ?? DateTime.now,
       _online = online ?? _networkAvailable,
       _hostActive =
           hostActive ?? BackgroundSessionGate.instance.isForegroundActive,
       _secondClassroom =
           secondClassroom ?? SecondClassroomBackground.instance.runMonitor,
       _sessionContinuity = sessionContinuity ?? _checkSessionContinuity,
       _usage = usage ?? DormUsageBackground.instance.run,
       _electricity =
           electricity ??
           DormElectricityBackground.instance.executeBackgroundCheck,
       _notice = notice ?? NoticeBackground.instance.runCheck,
       _grades = grades ?? _checkGrades,
       _widget = widget ?? (() => CampusWidgetBackground.instance.run());

  static final instance = CampusBackgroundMaintenance();

  Future<void> ensureMaintenanceScheduled() =>
      BackgroundTaskService.instance.ensureMaintenanceScheduled();

  final DateTime Function() _now;
  final Future<bool> Function() _online;
  final Future<bool> Function() _hostActive;
  final Future<bool> Function() _secondClassroom;
  final Future<bool> Function() _sessionContinuity;
  final Future<bool> Function() _usage;
  final Future<bool> Function() _electricity;
  final Future<bool> Function() _notice;
  final Future<bool> Function() _grades;
  final Future<bool> Function() _widget;
  Future<BackgroundWorkResult>? _running;

  Future<BackgroundWorkResult> run() {
    final pending = _running;
    if (pending != null) return pending;
    late final Future<BackgroundWorkResult> request;
    request = _run().whenComplete(() {
      if (identical(_running, request)) _running = null;
    });
    return _running = request;
  }

  static Future<bool> _networkAvailable() async {
    final network = CampusNetworkController.instance;
    await network.start();
    if (network.usesAndroidTransport) {
      return network.snapshot.value?.hasPhysicalNetwork == true &&
          network.epoch.isCurrent;
    }
    return (await Connectivity().checkConnectivity()).any(
      (state) => state != ConnectivityResult.none,
    );
  }

  Future<BackgroundWorkResult> _run() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    // Use the wakeup's time for every sibling. Slow requests must not move the
    // next deadline past the following periodic wakeup.
    final startedAt = _now().millisecondsSinceEpoch;
    var ok = true;
    var completed = false;
    var yielded = false;
    Future<void> due(
      String name,
      Duration interval,
      Future<bool> Function() action, {
      bool network = false,
      Duration cooldown = automaticRefreshCooldown,
    }) async {
      final key = 'campus_maintenance_v1_$name';
      final failureKey = '${key}_failure';
      bool recent(String key, Duration window) {
        final previous = prefs.getInt(key);
        return previous != null &&
            startedAt >= previous &&
            startedAt - previous < window.inMilliseconds;
      }

      if (recent(key, interval)) return;
      if (network && await _hostActive()) {
        yielded = true;
        return;
      }
      // Let WorkManager keep backing off the failed sibling. It may wake before
      // the cooldown expires, but that wakeup cannot issue the request again.
      if (recent(failureKey, cooldown)) {
        ok = false;
        return;
      }
      try {
        final succeeded = await action();
        // A task that yielded to a newly active host has used neither its
        // success interval nor its retry budget.
        if (network && await _hostActive()) {
          yielded = true;
          return;
        }
        if (succeeded) {
          final recorded = await prefs.setInt(key, startedAt);
          if (recorded && prefs.containsKey(failureKey)) {
            await prefs.remove(failureKey);
          }
          if (recorded) {
            completed = true;
          } else {
            ok = false;
          }
          return;
        }
      } catch (error, stackTrace) {
        AppLogger.instance.storage(
          LogLevel.warn,
          '校园后台维护失败: $name',
          error: error,
          stackTrace: stackTrace,
        );
        if (network && await _hostActive()) {
          yielded = true;
          return;
        }
      }
      ok = false;
      try {
        await prefs.setInt(failureKey, _now().millisecondsSinceEpoch);
      } catch (error, stackTrace) {
        AppLogger.instance.storage(
          LogLevel.warn,
          '校园后台维护无法写入冷却时间: $name',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    final hostActive = await _hostActive();
    var online = false;
    if (!hostActive) {
      try {
        online = await _online();
      } catch (error, stackTrace) {
        AppLogger.instance.network(
          LogLevel.warn,
          '后台校园网络前置检查失败',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    final canUseNetwork = !hostActive && online;
    // Retry upon connectivity recovery instead of consuming an offline hour.
    if (!hostActive && !online) ok = false;
    if (canUseNetwork) {
      // Enrollment has priority over the slower low-frequency refreshes.
      await due(
        'second_classroom',
        const Duration(hours: 1),
        _secondClassroom,
        network: true,
      );
      await due(
        'session_continuity',
        const Duration(hours: 4),
        _sessionContinuity,
        network: true,
      );
      await due('usage', const Duration(hours: 1), _usage, network: true);
      await due('grades', GradesService.refreshWindow, _grades, network: true);
    }
    await due('electricity', const Duration(hours: 1), _electricity);
    if (canUseNetwork) {
      await due(
        'notice',
        const Duration(hours: 2),
        _notice,
        network: true,
        cooldown: NoticeSyncStore.automaticAttemptInterval,
      );
      await due('widget', const Duration(hours: 3), _widget, network: true);
    }
    if (!ok) {
      return BackgroundWorkResult(
        completed ? BackgroundWorkStatus.degraded : BackgroundWorkStatus.retry,
        online ? 'resource_retry_pending' : 'network_unavailable',
        retry: true,
      );
    }
    if (hostActive || yielded) {
      return BackgroundWorkResult(
        completed
            ? BackgroundWorkStatus.degraded
            : BackgroundWorkStatus.skipped,
        'foreground_owns_network',
      );
    }
    return BackgroundWorkResult(
      completed ? BackgroundWorkStatus.success : BackgroundWorkStatus.skipped,
      completed ? 'resources_completed' : 'no_resources_due',
    );
  }

  static Future<bool> _checkGrades() async {
    final run = await BackgroundAuthRun.execute<bool>(
      label: '考试出分检查',
      body: (run) async {
        await run.pin({AuthRecoveryDomain.academic, AuthRecoveryDomain.cas});
        if (!await run.context.allowed()) return false;
        final dio = DioClient.instance;
        await dio.ensureInitialized();
        await dio.reloadPersistedCookies();
        await UnifiedAuthService.instance.restoreSession(
          syncWebViewCookies: false,
          clearIfInactive: true,
        );
        final auth = ZhengfangAuth.instance;
        await auth.restoreSession(clearIfInactive: true);
        final owner = auth.verifiedStudentId;
        if (owner == null) return true;
        if (!await run.context.allowed()) return false;
        run.recordChange(BackgroundSessionChangeKind.refreshed);
        await GradesService.instance.fetchGrades(owner, scheduled: true);
        return true;
      },
    );
    return run.value ?? false;
  }

  /// 低频主动续期：验证并恢复 CAS / 教务会话，避免用户数日后首次打开页面
  /// 才遇到登录页。登录仍只走既有 AutomaticLoginService 与持久 ticket 提交。
  static Future<bool> _checkSessionContinuity() async {
    final run = await BackgroundAuthRun.execute<bool>(
      label: '会话续期巡检',
      pinDomains: const {AuthRecoveryDomain.cas, AuthRecoveryDomain.academic},
      body: (session) async {
        if (!await session.context.allowed()) return false;
        await DioClient.instance.ensureInitialized();
        await DioClient.instance.reloadPersistedCookies();
        await UnifiedAuthService.instance.restoreSession(
          syncWebViewCookies: false,
          clearIfInactive: true,
        );
        await ZhengfangAuth.instance.restoreSession(clearIfInactive: true);
        if (!await session.context.allowed()) return false;

        final cas = await SessionContinuityCoordinator.instance
            .checkUnifiedSession(retryWhenLoggedOut: true);
        if (!await session.context.allowed()) return false;

        var recorded = false;
        switch (cas.outcome) {
          case UnifiedSessionContinuityOutcome.recovered:
            session.recordChange(BackgroundSessionChangeKind.committed);
            recorded = true;
            break;
          case UnifiedSessionContinuityOutcome.expired:
            session.recordChange(
              BackgroundSessionChangeKind.revoked,
              account: cas.account,
              readEpoch: () async {
                final disk = await AuthSessionPersistence.instance.readEpoch(
                  CredentialSessionDomain.unified,
                );
                final pinned = session.context.pinnedEpoch(
                  CredentialSessionDomain.unified,
                );
                return pinned != null && disk != pinned ? null : disk;
              },
            );
            recorded = true;
            break;
          case UnifiedSessionContinuityOutcome.skipped:
          case UnifiedSessionContinuityOutcome.healthy:
          case UnifiedSessionContinuityOutcome.recovering:
          case UnifiedSessionContinuityOutcome.unknown:
            break;
        }

        final academic = await AcademicAuthGuard.ensureSessionHealthy(
          caller: 'background_continuity',
        );
        if (!await session.context.allowed()) return false;
        if (!recorded && academic) {
          session.recordChange(BackgroundSessionChangeKind.refreshed);
        }
        // 忙碌 / 冷却 / 瞬时恢复失败交给 WorkManager 的失败退避再试；
        // 手动暂停或未开启自动恢复不反复消耗后台预算。
        return !cas.retryable;
      },
    );
    if (!run.claimed) return true;
    return run.value ?? false;
  }
}
