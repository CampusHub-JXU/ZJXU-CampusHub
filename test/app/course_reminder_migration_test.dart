import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/course_reminder_coordinator.dart';
import 'package:jxu_campus_hub/core/calendar/calendar_sync_models.dart';
import 'package:jxu_campus_hub/core/calendar/course_reminder_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const calendarChannel = MethodChannel(CalendarSyncProtocol.channelName);
  const reminderChannel = MethodChannel(CourseReminderChannel.channelName);

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(calendarChannel, null);
    messenger.setMockMethodCallHandler(reminderChannel, null);
  });

  for (final denied in [false, true]) {
    test(
      'keeps native reminders off when migration is ${denied ? 'denied' : 'unverified'}',
      () async {
        final methods = <String>[];
        messenger.setMockMethodCallHandler(calendarChannel, (call) async {
          methods.add(call.method);
          if (denied) throw PlatformException(code: 'permission_denied');
          return false;
        });
        messenger.setMockMethodCallHandler(reminderChannel, (call) async {
          methods.add(call.method);
          expect(call.method, 'getStatus');
          return <String, Object>{
            'enabled': false,
            'notificationsAllowed': true,
            'exactAlarmsAllowed': true,
            'scheduledCount': 0,
          };
        });

        final result = await CourseReminderCoordinator.instance.setEnabled(
          true,
        );

        expect(result, CourseReminderToggleResult.legacyCalendarBlocked);
        expect(methods, ['getStatus', 'muteLegacyOwnedReminders']);
      },
    );
  }
}
