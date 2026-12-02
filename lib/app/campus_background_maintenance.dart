import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/auth/background_session_gate.dart';
import '../core/logging/app_logger.dart';
import '../core/notification/background_task_service.dart';
import '../features/dorm_electricity/dorm_electricity_background.dart';
import '../features/dorm_electricity/dorm_usage_background.dart';
import '../features/notice/notice_background.dart';
import '../features/second_classroom/second_classroom_background.dart';
import 'campus_widget_background.dart';

/// One wakeup, independent resource deadlines and failure isolation. Successful
/// jobs do not repeat when WorkManager retries a failed sibling. Cache-only
/// alerts still run offline. Network jobs yield to the authenticated host.
class CampusBackgroundMaintenance {
  CampusBackgroundMaintenance({
    DateTime Function()? now,
    Future<bool> Function()? online,
    Future<bool> Function()? hostActive,
    Future<bool> Function()? secondClassroom,
    Future<bool> Function()? usage,
    Future<bool> Function()? electricity,
    Future<bool> Function()? notice,
    Future<bool> Function()? widget,
  }) : _now = now ?? DateTime.now,
       _online =
           online ??
           (() async => !(await Connectivity().checkConnectivity()).contains(
             ConnectivityResult.none,
           )),
       _hostActive =
           hostActive ?? BackgroundSessionGate.instance.isForegroundActive,
       _secondClassroom =
           secondClassroom ?? SecondClassroomBackground.instance.runMonitor,
       _usage = usage ?? DormUsageBackground.instance.run,
       _electricity =
           electricity ??
           DormElectricityBackground.instance.executeBackgroundCheck,
       _notice = notice ?? NoticeBackground.instance.runCheck,
       _widget = widget ?? (() => CampusWidgetBackground.instance.run());

  static final instance = CampusBackgroundMaintenance();

  Future<void> ensureMaintenanceScheduled() =>
      BackgroundTaskService.instance.ensureMaintenanceScheduled();

  final DateTime Function() _now;
  final Future<bool> Function() _online;
  final Future<bool> Function() _hostActive;
  final Future<bool> Function() _secondClassroom;
  final Future<bool> Function() _usage;
  final Future<bool> Function() _electricity;
  final Future<bool> Function() _notice;
  final Future<bool> Function() _widget;
  Future<bool>? _running;

  Future<bool> run() {
    final pending = _running;
    if (pending != null) return pending;
    late final Future<bool> request;
    request = _run().whenComplete(() {
      if (identical(_running, request)) _running = null;
    });
    return _running = request;
  }

  Future<bool> _run() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    // Use the wakeup's time for every sibling. Slow requests must not move the
    // next deadline past the following periodic wakeup.
    final startedAt = _now().millisecondsSinceEpoch;
    var ok = true;
    Future<void> due(
      String name,
      Duration interval,
      Future<bool> Function() action,
    ) async {
      final key = 'campus_maintenance_v1_$name';
      final previous = prefs.getInt(key);
      final now = startedAt;
      if (previous != null &&
          now >= previous &&
          now - previous < interval.inMilliseconds) {
        return;
      }
      try {
        if (await action()) {
          if (!await prefs.setInt(key, startedAt)) {
            ok = false;
          }
        } else {
          ok = false;
        }
      } catch (error, stackTrace) {
        ok = false;
        AppLogger.instance.storage(
          LogLevel.warn,
          '校园后台维护失败: $name',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    final hostActive = await _hostActive();
    final online = await _online();
    final canUseNetwork = !hostActive && online;
    // Retry upon connectivity recovery instead of consuming an offline hour.
    if (!hostActive && !online) ok = false;
    if (canUseNetwork) {
      // Enrollment has priority over the slower low-frequency refreshes.
      await due('second_classroom', const Duration(hours: 1), _secondClassroom);
      await due('usage', const Duration(hours: 1), _usage);
    }
    await due('electricity', const Duration(hours: 1), _electricity);
    if (canUseNetwork) {
      await due('notice', const Duration(hours: 2), _notice);
      await due('widget', const Duration(hours: 3), _widget);
    }
    return ok;
  }
}
