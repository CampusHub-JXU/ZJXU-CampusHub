import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/platform/foreground_monitor_channel.dart';
import 'package:jxu_campus_hub/core/system_surface/system_settings_launcher.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_auth.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_rapid_service.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_subscription_service.dart';

import '../../helpers/test_setup.dart';

class _Settings implements SystemSettingsGateway {
  @override
  Future<SystemBackgroundStatus> getStatus() async =>
      const SystemBackgroundStatus(
        notificationsEnabled: true,
        ignoringBatteryOptimizations: true,
      );
  @override
  Future<SystemSettingsOpenResult> open(
    SystemSettingsTarget target, {
    String? channelId,
  }) async => SystemSettingsOpenResult.target;
}

class _Platform extends ForegroundMonitorChannel {
  int starts = 0;
  final stops = <int>[];
  @override
  void onStopped(void Function(int) callback) {}
  @override
  Future<bool> start(int lease) async {
    starts++;
    return true;
  }

  @override
  Future<void> stop(int lease) async => stops.add(lease);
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
    entered.complete();
    return response.future;
  }
}

void main() {
  setUp(() async {
    await resetTestEnvironment();
    SystemSettingsLauncher.instance.setGatewayForTesting(_Settings());
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: 'fictional-a',
    );
    final subscriptions = SecondClassroomSubscriptionService.instance;
    await subscriptions.addRuleSubscription('虚构活动');
    await subscriptions.setAutoEnrollEnabled(true);
  });
  tearDown(() => SystemSettingsLauncher.instance.setGatewayForTesting(null));

  test(
    'stop waits for startup authentication and prevents a late service start',
    () async {
      final platform = _Platform();
      final session = _Session();
      final monitor = SecondClassroomRapidService(
        platform: platform,
        session: session,
      );
      final starting = monitor.start();
      await session.entered.future;
      var stopped = false;
      final stopping = monitor.stop().then((_) => stopped = true);
      await Future<void>.delayed(Duration.zero);
      expect(stopped, isFalse);
      expect(monitor.starting, isTrue);
      session.response.complete(SecondClassroomAuthState.authenticated);
      await starting;
      await stopping;
      expect(platform.starts, 0);
      expect(platform.stops, isNotEmpty);
      expect(monitor.running, isFalse);
      expect(monitor.starting, isFalse);
      expect(monitor.message, '已关闭后台监测');
      monitor.dispose();
    },
  );
}
