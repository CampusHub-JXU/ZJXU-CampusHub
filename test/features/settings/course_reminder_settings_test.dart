import 'package:jxu_campus_hub/core/calendar/calendar_reminder_settings.dart';
import 'package:jxu_campus_hub/core/theme/page_transition_activity.dart';
import 'package:jxu_campus_hub/shared/widgets/app_dropdown.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/campus.dart' show CampusButton, CampusSwitch;
import 'package:material_ui/material_ui.dart';

import 'package:jxu_campus_hub/app/course_reminder_coordinator.dart';
import 'package:jxu_campus_hub/core/calendar/calendar_event_ledger_store.dart';
import 'package:jxu_campus_hub/core/calendar/calendar_sync_control.dart';
import 'package:jxu_campus_hub/core/calendar/calendar_sync_models.dart';
import 'package:jxu_campus_hub/core/calendar/course_reminder_channel.dart';
import 'package:jxu_campus_hub/core/calendar/course_reminder_control.dart';
import 'package:jxu_campus_hub/core/system_surface/system_settings_launcher.dart';
import 'package:jxu_campus_hub/features/settings/settings_page.dart';

import '../../helpers/fake_calendar_sync_native.dart';
import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const calendarChannel = MethodChannel(CalendarSyncProtocol.channelName);
  const reminderChannel = MethodChannel(CourseReminderChannel.channelName);
  const perTestTimeout = Timeout(Duration(seconds: 30));

  late FakeCalendarSyncNative calendarNative;
  late _FakeCourseReminderNative reminderNative;
  late _FakeSystemSettingsGateway systemSettingsGateway;
  late bool coreQueuesArmed;

  setUp(() async {
    await resetTestEnvironment();
    coreQueuesArmed = false;
    calendarNative = FakeCalendarSyncNative();
    reminderNative = _FakeCourseReminderNative();
    systemSettingsGateway = _FakeSystemSettingsGateway();
    SystemSettingsLauncher.instance.setGatewayForTesting(systemSettingsGateway);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(calendarChannel, calendarNative.handle);
    messenger.setMockMethodCallHandler(reminderChannel, reminderNative.handle);
  });

  tearDown(() {
    reminderNative.releaseGates();
    SystemSettingsLauncher.instance.setGatewayForTesting(null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(calendarChannel, null);
    messenger.setMockMethodCallHandler(reminderChannel, null);
  });

  void armCoreQueuesInTestZone() {
    if (coreQueuesArmed) return;
    coreQueuesArmed = true;
    CalendarSyncControl.instance.debugReset();
    CalendarEventLedgerStore.instance.debugReset();
    CourseReminderControl.instance.debugReset();
  }

  Future<void> pumpSettingsPage(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    armCoreQueuesInTestZone();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: platform),
        home: const SettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> revealCourseReminder(WidgetTester tester) async {
    final row = find.byKey(const Key('course_reminder_row'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
  }

  Finder reminderSwitch() => find.byKey(const Key('course_reminder_switch'));

  bool reminderSwitchValue(WidgetTester tester) =>
      tester.widget<CampusSwitch>(reminderSwitch()).value;

  Future<void> sendLifecycleState(WidgetTester tester, String state) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SystemChannels.lifecycle.name,
          const StringCodec().encodeMessage(state),
          (_) {},
        );
    await tester.pumpAndSettle();
  }

  testWidgets('Android 默认关闭并与写入系统日历独立展示；iOS 隐藏课前提醒但展示写入系统日历', (tester) async {
    await pumpSettingsPage(tester);
    expect(find.text('写入系统日历'), findsOneWidget);
    await revealCourseReminder(tester);

    expect(find.text('课前提醒'), findsOneWidget);
    expect(reminderSwitchValue(tester), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpSettingsPage(tester, platform: TargetPlatform.iOS);
    await tester.scrollUntilVisible(
      find.text('写入系统日历'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('课前提醒'), findsNothing);
    expect(find.text('写入系统日历'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byType(EditableText),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byType(EditableText), '日历 导出');
    await tester.pumpAndSettle();
    expect(find.text('写入系统日历'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '课前 原生');
    await tester.pumpAndSettle();
    expect(find.text('未找到相关设置'), findsOneWidget);
  }, timeout: perTestTimeout);

  testWidgets('切换课前提醒开关调用调度控制并可开启与关闭', (tester) async {
    reminderNative.scheduledCount = 4;
    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(calendarNative.muteLegacyCalls, 1);
    expect(reminderNative.setEnabledCalls, [true]);
    expect(CourseReminderCoordinator.instance.enabled, isTrue);
    expect(reminderSwitchValue(tester), isTrue);
    expect(CourseReminderCoordinator.instance.status.scheduledCount, 4);
    expect(find.text('课前提醒已开启'), findsOneWidget);
    // 仅开启课前提醒不会开启系统日历导出。
    expect(CalendarSyncControl.instance.state, CalendarSyncControlState.off);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(reminderNative.setEnabledCalls, [true, false]);
    expect(CourseReminderCoordinator.instance.enabled, isFalse);
    expect(reminderSwitchValue(tester), isFalse);
    expect(find.text('课前提醒已关闭'), findsOneWidget);
  }, timeout: perTestTimeout);

  testWidgets('返回 legacyCalendarBlocked 时提示并引导打开既有日历清理入口', (tester) async {
    calendarNative.muteLegacyRemindersResult = false;
    calendarNative.ownedCalendars = const <CalendarOwnedCalendarInfo>[
      CalendarOwnedCalendarInfo(
        calendarId: 42,
        displayName: '课程日历',
        writable: true,
      ),
    ];
    calendarNative.ownedEvents = <int, List<CalendarSyncOwnedEvent>>{
      42: const <CalendarSyncOwnedEvent>[
        CalendarSyncOwnedEvent(
          opaqueId: '00000001-0000-4000-8000-000000000000',
          eventId: 7,
        ),
      ],
    };

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(reminderNative.setEnabledCalls, isEmpty);
    expect(reminderSwitchValue(tester), isFalse);
    expect(find.text('无法关闭旧日历提醒'), findsOneWidget);
    expect(find.widgetWithText(CampusButton, '扫描遗留日程'), findsOneWidget);

    await tester.tap(find.widgetWithText(CampusButton, '扫描遗留日程'));
    await tester.pumpAndSettle();

    // 已直接进入既有遗留日程扫描预览入口。
    expect(calendarNative.listOwnedCalls, 1);
    expect(calendarNative.scanOwnedCalls, 1);
    expect(find.textContaining('发现 1 条带当前应用标记的遗留日程'), findsOneWidget);
  }, timeout: perTestTimeout);

  testWidgets('通知权限授予但精确闹钟未授予时展示降级提示与授权入口，返回刷新后消除', (tester) async {
    reminderNative.notificationsAllowed = true;
    reminderNative.exactAlarmsAllowed = false;

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(reminderSwitchValue(tester), isTrue);
    expect(find.textContaining('提醒可能存在延迟'), findsWidgets);
    expect(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('course_reminder_notification_warning')),
      findsNothing,
    );

    await tester.ensureVisible(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
    );
    await tester.tap(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
    );
    await tester.pumpAndSettle();

    expect(systemSettingsGateway.opens, [SystemSettingsTarget.exactAlarms]);

    // 从系统设置返回并已授权精确闹钟：降级提示自动消失。
    reminderNative.exactAlarmsAllowed = true;
    await sendLifecycleState(tester, 'AppLifecycleState.resumed');

    expect(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
      findsNothing,
    );
  }, timeout: perTestTimeout);

  testWidgets('通知被拒时保留旧日历提醒，授权后可手动重试', (tester) async {
    reminderNative.notificationsAllowed = false;
    reminderNative.exactAlarmsAllowed = false;

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(reminderSwitchValue(tester), isFalse);
    final warning = find.byKey(
      const Key('course_reminder_notification_warning'),
    );
    expect(warning, findsOneWidget);
    expect(find.text('通知未开启'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(calendarNative.muteLegacyCalls, 0);

    await tester.ensureVisible(warning);
    await tester.pumpAndSettle();
    await tester.tap(warning);
    await tester.pumpAndSettle();
    expect(systemSettingsGateway.opens, [SystemSettingsTarget.notifications]);

    reminderNative.notificationsAllowed = true;
    await sendLifecycleState(tester, 'AppLifecycleState.resumed');
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    await revealCourseReminder(tester);
    expect(warning, findsNothing);
    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();
    expect(reminderSwitchValue(tester), isTrue);
    expect(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
      findsOneWidget,
    );
  }, timeout: perTestTimeout);

  testWidgets('系统设置跳转降级时给出真实页面提示', (tester) async {
    reminderNative.enabled = true;
    reminderNative.notificationsAllowed = true;
    reminderNative.exactAlarmsAllowed = false;
    systemSettingsGateway.openResult = SystemSettingsOpenResult.appDetails;

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.ensureVisible(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
    );
    await tester.tap(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('未能直达精确闹钟设置'), findsOneWidget);
    expect(find.textContaining('已打开应用详情页'), findsOneWidget);
  }, timeout: perTestTimeout);

  testWidgets('课前提醒连续变更在转场中合并，空闲后显示最新值', (tester) async {
    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);
    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('calendar_reminder_dropdown')),
    );

    final transitions = PageTransitionActivity.instance;
    transitions.debugMaxHold = const Duration(minutes: 1);
    transitions.acquire();
    try {
      await CalendarReminderSettings.instance.setReminderMinutes(5);
      await CalendarReminderSettings.instance.setReminderMinutes(30);
      await tester.pump();

      expect(CalendarReminderSettings.instance.reminderMinutes, 30);
      expect(
        tester
            .widget<AppDropdown<int>>(
              find.byKey(const Key('calendar_reminder_dropdown')),
            )
            .value,
        20,
      );

      transitions.release();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AppDropdown<int>>(
              find.byKey(const Key('calendar_reminder_dropdown')),
            )
            .value,
        30,
      );
    } finally {
      if (transitions.isBusy) transitions.release();
    }
  });

  testWidgets('设置搜索可命中课前提醒与提醒时间', (tester) async {
    await pumpSettingsPage(tester);

    await tester.enterText(find.byType(EditableText), '课前提醒');
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('course_reminder_switch')), findsOneWidget);
    expect(find.byKey(const Key('calendar_reminder_dropdown')), findsNothing);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(CourseReminderCoordinator.instance.enabled, isTrue);
    expect(reminderSwitchValue(tester), isTrue);
    expect(find.byKey(const Key('calendar_reminder_dropdown')), findsOneWidget);
  }, timeout: perTestTimeout);

  testWidgets('开关请求在途时忽略重复点击', (tester) async {
    final gate = Completer<void>();
    reminderNative.setEnabledGate = gate;

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pump();

    gate.complete();
    await tester.pumpAndSettle();

    expect(reminderNative.setEnabledCalls, [true]);
    expect(reminderSwitchValue(tester), isTrue);
  }, timeout: perTestTimeout);

  testWidgets('日历同步开启中触发 legacyCalendarBlocked 可引导进入关闭并扫描流程', (tester) async {
    armCoreQueuesInTestZone();
    final enabled = await CalendarSyncControl.instance.enable(
      ownerKey: '20230001',
      calendarId: 42,
    );
    expect(enabled.enabled, isTrue);

    calendarNative.muteLegacyRemindersResult = false;
    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(find.text('无法关闭旧日历提醒'), findsOneWidget);
    await tester.tap(find.widgetWithText(CampusButton, '扫描遗留日程'));
    await tester.pumpAndSettle();

    expect(find.text('关闭课表日历同步'), findsOneWidget);
    expect(find.text('关闭并扫描'), findsOneWidget);
  }, timeout: perTestTimeout);

  testWidgets('原生调用失败时保持关闭并提示失败', (tester) async {
    reminderNative.throwOnSetEnabled = true;

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    await tester.tap(find.byKey(const Key('course_reminder_row')));
    await tester.pumpAndSettle();

    expect(reminderSwitchValue(tester), isFalse);
    expect(find.text('课前提醒设置失败，请稍后重试'), findsOneWidget);
  }, timeout: perTestTimeout);

  testWidgets('360 宽 / 2 倍字号下含降级提示的课前提醒区域不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    reminderNative.enabled = true;
    reminderNative.notificationsAllowed = true;
    reminderNative.exactAlarmsAllowed = false;

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);
    expect(
      find.byKey(const Key('course_reminder_exact_alarm_warning')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, timeout: perTestTimeout);

  testWidgets('已开启课前提醒时可直达课前提醒通知渠道与实时通知权限页', (tester) async {
    reminderNative.enabled = true;
    reminderNative.notificationsAllowed = true;
    reminderNative.exactAlarmsAllowed = true;
    reminderNative.promotedNotificationsSupported = true;
    reminderNative.promotedNotificationsAllowed = false;

    await pumpSettingsPage(tester);
    await revealCourseReminder(tester);

    final channelRow = find.byKey(
      const Key('course_reminder_channel_settings'),
    );
    await tester.scrollUntilVisible(
      channelRow,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(channelRow);
    await tester.pumpAndSettle();
    await tester.tap(channelRow);
    await tester.pumpAndSettle();

    expect(systemSettingsGateway.opens, [
      SystemSettingsTarget.notificationChannel,
    ]);
    expect(systemSettingsGateway.channelIds, [
      CourseReminderChannel.notificationChannelId,
    ]);

    final liveUpdateRow = find.byKey(
      const Key('course_reminder_live_update_warning'),
    );
    await tester.scrollUntilVisible(
      liveUpdateRow,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(liveUpdateRow);
    await tester.pumpAndSettle();
    await tester.tap(liveUpdateRow);
    await tester.pumpAndSettle();

    expect(systemSettingsGateway.opens, [
      SystemSettingsTarget.notificationChannel,
      SystemSettingsTarget.promotedNotifications,
    ]);
  }, timeout: perTestTimeout);
}

class _FakeCourseReminderNative {
  bool enabled = false;
  bool notificationsAllowed = true;
  bool exactAlarmsAllowed = true;
  int scheduledCount = 0;
  bool promotedNotificationsSupported = false;
  bool promotedNotificationsAllowed = false;
  bool throwOnSetEnabled = false;

  final List<bool> setEnabledCalls = <bool>[];
  Completer<void>? setEnabledGate;

  void releaseGates() {
    final gate = setEnabledGate;
    setEnabledGate = null;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'getStatus':
        return _snapshot();
      case 'setEnabled':
        if (throwOnSetEnabled) {
          throw PlatformException(code: 'unavailable');
        }
        final next =
            (call.arguments as Map<Object?, Object?>)['enabled'] as bool;
        setEnabledCalls.add(next);
        final gate = setEnabledGate;
        if (gate != null) {
          setEnabledGate = null;
          await gate.future;
        }
        enabled = next;
        return _snapshot();
      case 'rebuild':
      case 'replaceSnapshot':
        return _snapshot();
      default:
        return null;
    }
  }

  Map<String, Object?> _snapshot() => <String, Object?>{
    'enabled': enabled,
    'notificationsAllowed': notificationsAllowed,
    'exactAlarmsAllowed': exactAlarmsAllowed,
    'scheduledCount': enabled && notificationsAllowed ? scheduledCount : 0,
    'promotedNotificationsSupported': promotedNotificationsSupported,
    'promotedNotificationsAllowed': promotedNotificationsAllowed,
  };
}

class _FakeSystemSettingsGateway implements SystemSettingsGateway {
  final List<SystemSettingsTarget> opens = <SystemSettingsTarget>[];
  final List<String?> channelIds = <String?>[];
  SystemSettingsOpenResult openResult = SystemSettingsOpenResult.target;

  @override
  Future<SystemSettingsOpenResult> open(
    SystemSettingsTarget target, {
    String? channelId,
  }) async {
    opens.add(target);
    channelIds.add(channelId);
    return openResult;
  }

  @override
  Future<SystemBackgroundStatus> getStatus() async =>
      const SystemBackgroundStatus();
}
