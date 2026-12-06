import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/calendar/course_reminder_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const native = MethodChannel(CourseReminderChannel.channelName);
  const bridge = CourseReminderChannel();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      return {
        'enabled': true,
        'notificationsAllowed': true,
        'exactAlarmsAllowed': false,
        'scheduledCount': 1,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(native, null));

  test('传输快照和降级状态，退出清空 scope', () async {
    final status = await bridge.replaceSnapshot(
      scope: 'account-hash',
      occurrences: const [
        CourseReminderOccurrence(
          id: 'occurrence-hash',
          triggerMillis: 1000,
          startMillis: 2000,
          title: '数学',
          location: 'A101',
        ),
      ],
    );
    expect(status.enabled, isTrue);
    expect(status.notificationsAllowed, isTrue);
    expect(status.exactAlarmsAllowed, isFalse);
    expect(status.scheduledCount, 1);
    expect(status.promotedNotificationsSupported, isFalse);
    expect(status.promotedNotificationsAllowed, isFalse);
    expect(calls.single.method, 'replaceSnapshot');
    expect(calls.single.arguments, {
      'scope': 'account-hash',
      'occurrences': [
        {
          'id': 'occurrence-hash',
          'triggerMillis': 1000,
          'startMillis': 2000,
          'title': '数学',
          'location': 'A101',
        },
      ],
    });

    await bridge.replaceSnapshot(scope: null);
    await bridge.setEnabled(false);
    await bridge.rebuild();
    expect(calls[1].arguments, {'scope': null, 'occurrences': null});
    expect(calls[2].method, 'setEnabled');
    expect(calls[2].arguments, {'enabled': false});
    expect(calls[3].method, 'rebuild');
  });

  test('解析实时通知支持与授权状态', () async {
    messenger.setMockMethodCallHandler(native, (call) async {
      return {
        'enabled': true,
        'notificationsAllowed': true,
        'exactAlarmsAllowed': true,
        'scheduledCount': 2,
        'promotedNotificationsSupported': true,
        'promotedNotificationsAllowed': true,
      };
    });

    final status = await bridge.getStatus();
    expect(status.promotedNotificationsSupported, isTrue);
    expect(status.promotedNotificationsAllowed, isTrue);
  });
}
