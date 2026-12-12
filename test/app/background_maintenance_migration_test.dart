import 'package:flutter_test/flutter_test.dart';
import 'package:workmanager/workmanager.dart';
import 'package:jxu_campus_hub/app/background_task_dispatcher.dart';
import 'package:jxu_campus_hub/core/notification/background_task_service.dart';
import 'package:jxu_campus_hub/features/dorm_electricity/dorm_electricity_background.dart';

class _Platform extends WorkmanagerPlatform {
  final events = <String>[];
  bool failInstall = false;
  @override
  Future<void> registerOneOffTask(
    String uniqueName,
    String taskName, {
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    OutOfQuotaPolicy? outOfQuotaPolicy,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async {
    expect(uniqueName, isNot(campusBackgroundMaintenanceTask));
    expect(taskName, campusBackgroundMaintenanceTask);
    expect(initialDelay, const Duration(seconds: 8));
    expect(existingWorkPolicy, ExistingWorkPolicy.keep);
    expect(inputData?['debugManual'], true);
    events.add('manual');
  }

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async {
    expect(uniqueName, campusBackgroundMaintenanceTask);
    expect(frequency, const Duration(hours: 1));
    expect(constraints, isNull);
    expect(existingWorkPolicy, ExistingPeriodicWorkPolicy.keep);
    events.add('install');
    if (failInstall) throw StateError('platform unavailable');
  }

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {
    events.add(uniqueName);
    if (uniqueName == 'dormElectricityCheck') throw StateError('cancel failed');
  }
}

void main() {
  late WorkmanagerPlatform original;
  late _Platform platform;
  setUp(() {
    original = WorkmanagerPlatform.instance;
    platform = _Platform();
    WorkmanagerPlatform.instance = platform;
  });
  tearDown(() => WorkmanagerPlatform.instance = original);

  test('manual debug run leaves periodic maintenance intact', () async {
    await BackgroundTaskService.instance.scheduleDebugMaintenance();
    expect(platform.events, ['manual']);
  });

  test('replacement installs before all legacy jobs are cancelled', () async {
    await scheduleCampusBackgroundMaintenance();
    expect(platform.events.first, 'install');
    expect(platform.events, hasLength(6));
    expect(
      platform.events.skip(1),
      isNot(contains(campusBackgroundMaintenanceTask)),
    );
  });
  test('failed replacement preserves legacy schedules', () async {
    platform.failInstall = true;
    await expectLater(scheduleCampusBackgroundMaintenance(), throwsStateError);
    expect(platform.events, ['install']);
  });
  test('disabling electricity does not cancel shared maintenance', () async {
    await expectLater(
      DormElectricityBackground.instance.scheduler.cancelPeriodicTask(),
      throwsStateError,
    );
    expect(platform.events, ['dormElectricityCheck']);
  });
}
