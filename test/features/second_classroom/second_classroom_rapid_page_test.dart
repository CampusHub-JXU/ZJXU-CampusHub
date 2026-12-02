import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jxu_campus_hub/core/system_surface/system_settings_launcher.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_rapid_page.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_rapid_service.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_model.dart';
import 'package:jxu_campus_hub/core/platform/foreground_monitor_channel.dart';

import '../../helpers/test_setup.dart';

class _Platform extends ForegroundMonitorChannel {
  @override
  void onStopped(void Function(int) callback) {}
}

class _Monitor extends SecondClassroomRapidService {
  _Monitor() : super(platform: _Platform());
  bool active = true;
  int previews = 0;
  @override
  bool get running => active;
  @override
  bool get starting => false;
  @override
  Future<List<SecondClassroomActivity>> loadCandidates() async {
    previews++;
    return [];
  }

  @override
  Future<void> stop([String message = '已关闭后台监测']) async {
    active = false;
    notifyListeners();
  }
}

class _Settings implements SystemSettingsGateway {
  var status = const SystemBackgroundStatus(
    notificationsEnabled: false,
    ignoringBatteryOptimizations: false,
  );
  final opened = <SystemSettingsTarget>[];
  @override
  Future<SystemBackgroundStatus> getStatus() async => status;
  @override
  Future<SystemSettingsOpenResult> open(
    SystemSettingsTarget target, {
    String? channelId,
  }) async {
    opened.add(target);
    return SystemSettingsOpenResult.target;
  }
}

void main() {
  late _Settings settings;
  setUp(() async {
    await resetTestEnvironment();
    settings = _Settings();
    SystemSettingsLauncher.instance.setGatewayForTesting(settings);
  });
  tearDown(() => SystemSettingsLauncher.instance.setGatewayForTesting(null));

  testWidgets(
    'opening during monitoring then stopping never leaves a spinner',
    (tester) async {
      final monitor = _Monitor();
      await tester.pumpWidget(
        MaterialApp(home: SecondClassroomRapidPage(service: monitor)),
      );
      await tester.pumpAndSettle();
      expect(monitor.previews, 0);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await monitor.stop();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('点击刷新可查看当前命中活动。'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      monitor.dispose();
    },
  );

  testWidgets(
    'permission guide is opt-in and checks actual grants between steps',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: SecondClassroomRapidPage()),
      );
      await tester.pumpAndSettle();
      expect(settings.opened, isEmpty);
      final authorize = find.text('授权后台运行');
      await tester.ensureVisible(authorize);
      await tester.tap(authorize);
      await tester.pumpAndSettle();
      expect(settings.opened, [SystemSettingsTarget.notifications]);
      // Simply opening settings must not grant anything.
      expect(find.text('授权后台运行'), findsOneWidget);
      settings.status = const SystemBackgroundStatus(
        notificationsEnabled: true,
        ignoringBatteryOptimizations: false,
      );
      await tester.tap(authorize);
      await tester.pumpAndSettle();
      expect(settings.opened.last, SystemSettingsTarget.batteryOptimization);
      final start = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '开启持续后台报名'),
      );
      expect(start.onPressed, isNull);
    },
  );
}
