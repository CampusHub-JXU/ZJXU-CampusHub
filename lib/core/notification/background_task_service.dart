import 'package:flutter/foundation.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:workmanager/workmanager.dart';

/// Shared low-frequency maintenance task for cache-only checks and ordinary
/// background subscriptions. Continuous enrollment uses its foreground
/// service while active and does not need a second periodic WorkManager task.
const campusBackgroundMaintenanceTask = 'campusBackgroundMaintenance';

/// 通用后台任务调度服务（WorkManager 薄封装）。
///
/// core 层只保留与业务无关的调度能力：初始化时区与 WorkManager、
/// 注册/取消周期任务。具体业务任务（电费检查、第二课堂监控等）
/// 由各 feature 承载，回调 dispatcher 与任务注册统一在 app 组合层接线。
class BackgroundTaskService {
  BackgroundTaskService._();
  static final instance = BackgroundTaskService._();

  bool _initialized = false;

  /// Features share one hourly worker; disabling a feature only cancels its
  /// legacy worker. Each action still checks its own persisted opt-in/identity.
  Future<void> ensureMaintenanceScheduled() => registerPeriodicTask(
    uniqueName: campusBackgroundMaintenanceTask,
    frequency: const Duration(hours: 1),
  );

  Future<void> scheduleDebugMaintenance() async {
    if (!kDebugMode || defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('Android debug only');
    }
    // Give the tester time to background the app and release the foreground session.
    await Workmanager().registerOneOffTask(
      '$campusBackgroundMaintenanceTask.debug',
      campusBackgroundMaintenanceTask,
      initialDelay: const Duration(seconds: 8),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      inputData: const {'debugManual': true},
    );
  }

  /// 初始化时区数据与 WorkManager。
  ///
  /// [callbackDispatcher] 由外部注入（app 层组合），core 不感知具体业务。
  Future<void> initialize({required void Function() callbackDispatcher}) async {
    if (_initialized) return;

    tz_data.initializeTimeZones();

    await Workmanager().initialize(callbackDispatcher);

    _initialized = true;
  }

  /// 注册周期性后台任务（同名任务已存在时保持原配置不变）。
  Future<void> registerPeriodicTask({
    required String uniqueName,
    required Duration frequency,
    Duration? initialDelay,
    Constraints? constraints,
  }) async {
    await Workmanager().registerPeriodicTask(
      uniqueName,
      uniqueName,
      frequency: frequency,
      initialDelay: initialDelay,
      constraints: constraints,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }

  /// 按唯一名取消已注册的后台任务。
  Future<void> cancelTask(String uniqueName) async {
    await Workmanager().cancelByUniqueName(uniqueName);
  }
}
