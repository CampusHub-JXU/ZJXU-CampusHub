import 'package:workmanager/workmanager.dart';

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_model.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_service.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_auth.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_rapid_service.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_subscription_service.dart';

import '../../helpers/test_setup.dart';

import 'package:jxu_campus_hub/features/second_classroom/second_classroom_enroll_gateway.dart';

class _Activities extends SecondClassroomService {
  int scans = 0;
  final items = <SecondClassroomActivity>[];
  @override
  Future<List<SecondClassroomActivity>> fetchEnrollmentCandidates({
    CancelToken? cancelToken,
  }) async {
    scans++;
    return items;
  }

  @override
  Future<SecondClassroomActivityDetail> fetchActivityDetail(
    int id, {
    bool authenticated = false,
    CancelToken? cancelToken,
  }) async => SecondClassroomActivityDetail(
    activity: items.firstWhere((a) => a.id == id),
    signUpMode: '',
    limitedCollege: '',
    limitedGrade: '',
    hasCredit: false,
    isFavorite: false,
    isInRegistrationTime: true,
    registrationState: SecondClassroomRegistrationState.notRegistered,
    requiresRegistrationForm: false,
  );
}

class _Session extends SecondClassroomAuth {
  _Session() : super(bindAuthListener: false);
  final entered = Completer<void>();
  final response = Completer<SecondClassroomAuthState>();
  @override
  Future<SecondClassroomAuthState> ensureSession({
    bool force = false,
    bool forceWebVpn = false,
  }) {
    if (!entered.isCompleted) entered.complete();
    return response.future;
  }
}

class _Platform extends WorkmanagerPlatform {
  final events = <String>[];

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
    expect(uniqueName, startsWith('$enrollmentWork.'));
    expect(taskName, enrollmentWork);
    expect(tag, enrollmentWork);
    expect(constraints?.networkType, NetworkType.connected);
    expect(existingWorkPolicy, ExistingWorkPolicy.keep);
    expect(foregroundServiceConfig, isNull);
    events.add('schedule');
  }

  @override
  Future<void> cancelByTag(String tag) async {
    expect(tag, enrollmentWork);
    events.add('cancel');
  }
}

void main() {
  setUp(() async {
    await resetTestEnvironment();

    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'fictional-a',
    );
    final subscriptions = SecondClassroomSubscriptionService.instance;
    await subscriptions.addRuleSubscription('虚构活动');
    await subscriptions.setAutoEnrollEnabled(true);
  });

  final subscriptions = SecondClassroomSubscriptionService.instance;
  late _Activities activities;
  late _GuardedGateway gateway;
  late _Session session;
  late List<DateTime> scheduled;
  late List<int> notices;
  var now = DateTime(2026, 12, 15);
  SecondClassroomRapidService make() => SecondClassroomRapidService(
    session: session,
    activities: activities,
    gateway: gateway,
    now: () => now,
    schedule: (when) async => scheduled.add(when),
    notify: ({
      required id,
      required title,
      required body,
      required payload,
    }) async => notices.add(id),
  );
  setUp(() {
    activities = _Activities();
    gateway = _GuardedGateway();
    session = _Session()
      ..response.complete(SecondClassroomAuthState.authenticated);
    scheduled = [];
    notices = [];
  });
  test(
    'one scan across simultaneous calls and worker restarts, new rules rescan',
    () async {
      final monitor = make();
      await Future.wait([monitor.check(), monitor.check()]);
      expect(scheduled.single, now.add(const Duration(minutes: 10)));
      await make().check();
      expect(activities.scans, 1);
      await subscriptions.addRuleSubscription('新规则');
      await make().check();
      expect(activities.scans, 2);
      expect(notices, isEmpty);
    },
  );
  test('Android schedules network-only work without foreground service and cancels by tag', () async {
    final original = WorkmanagerPlatform.instance;
    final platform = _Platform();
    WorkmanagerPlatform.instance = platform;
    addTearDown(() => WorkmanagerPlatform.instance = original);
    final monitor = SecondClassroomRapidService(
      session: session,
      activities: activities,
    );
    await monitor.check();
    await monitor.cancelScheduled();
    expect(platform.events, ['schedule', 'cancel']);
  });
  test('switch off while authenticating cancels late work', () async {
    session = _Session();
    final monitor = make();
    final checking = monitor.check();
    await session.entered.future;
    await subscriptions.setAutoEnrollEnabled(false);
    final stopping = monitor.cancelScheduled();
    session.response.complete(SecondClassroomAuthState.authenticated);
    await Future.wait([checking, stopping]);
    expect(activities.scans, 0);
    expect(scheduled, isEmpty);
  });
  test(
    'confirmed successes share a notification and survive restart',
    () async {
      for (final id in [701, 702]) {
        activities.items.add(
          SecondClassroomActivity.fromJson({'id': id, 'mc': '虚构活动$id'}),
        );
      }
      await make().check();
      expect(gateway.submitted, [701, 702]);
      expect(notices, [SecondClassroomRapidService.successId]);
      now = now.add(const Duration(minutes: 10));
      await make().check();
      expect(notices, hasLength(1));
      expect(gateway.submitted, [701, 702]);
    },
  );
  test('removing a rule while preparing blocks submission', () async {
    activities.items.add(
      SecondClassroomActivity.fromJson({'id': 703, 'mc': '虚构活动'}),
    );
    gateway.pause = Completer<void>();
    final checking = make().check();
    await gateway.entered.future;
    await subscriptions.removeRuleSubscription(
      (await subscriptions.loadRuleSubscriptions()).single,
    );
    gateway.pause!.complete();
    await checking;
    expect(gateway.guards, [false]);
    expect(notices, isEmpty);
  });
}

class _GuardedGateway extends SecondClassroomEnrollGateway {
  final submitted = <int>[];
  final guards = <bool>[];
  final entered = Completer<void>();
  Completer<void>? pause;
  @override
  Future<bool> isAutoEnrollEnabled() async => true;
  @override
  Future<SecondClassroomEnrollResult> submit(
    SecondClassroomActivity activity, {
    SecondClassroomActivityDetail? preparedDetail,
    Future<bool> Function()? maySubmit,
    CancelToken? cancelToken,
  }) async {
    if (!entered.isCompleted) entered.complete();
    await pause?.future;
    final allowed = maySubmit != null && await maySubmit();
    guards.add(allowed);
    if (allowed) submitted.add(activity.id);
    return allowed
        ? SecondClassroomEnrollResult.done
        : SecondClassroomEnrollResult.unavailable;
  }
}
