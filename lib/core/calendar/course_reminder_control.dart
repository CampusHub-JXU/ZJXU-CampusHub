import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../logging/app_logger.dart';
import '../notification/app_notification_service.dart';
import 'calendar_sync_channel.dart';
import 'calendar_sync_models.dart';
import 'course_reminder_channel.dart';

export 'course_reminder_channel.dart' show CourseReminderStatus;

enum CourseReminderToggleResult {
  updated,

  /// Keep old calendar alarms intact until new notifications are available.
  notificationsBlocked,

  /// Offer the existing legacy calendar cleanup entry when migration is blocked.
  legacyCalendarBlocked,

  failed,
}

/// Core control state and channel bridge for native course reminders.
///
/// Feature UIs read status and toggle reminders through this controller so
/// `features/` stays decoupled from `app/`. `CourseReminderCoordinator`
/// attaches schedule snapshot publishing hooks when started.
class CourseReminderControl extends ChangeNotifier {
  CourseReminderControl._();

  static final CourseReminderControl instance = CourseReminderControl._();

  final _channel = const CourseReminderChannel();
  final _calendarChannel = MethodChannelCalendarSyncChannel();
  Future<void> _queue = Future.value();
  CourseReminderStatus _status = const CourseReminderStatus();
  Future<void> Function()? _onPublishRequested;
  Future<void> Function()? _onResumedRebuild;

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  CourseReminderStatus get status => _status;
  bool get enabled => _status.enabled;

  void attachCoordinatorHooks({
    required Future<void> Function() onPublishRequested,
    required Future<void> Function() onResumedRebuild,
  }) {
    _onPublishRequested = onPublishRequested;
    _onResumedRebuild = onResumedRebuild;
  }

  @visibleForTesting
  void debugReset() {
    _status = const CourseReminderStatus();
    _queue = Future.value();
    _onPublishRequested = null;
    _onResumedRebuild = null;
  }

  Future<void> refreshStatus() {
    if (!isSupported) return Future<void>.value();
    return enqueue(() async {
      try {
        updateStatus(await _channel.getStatus());
      } on MissingPluginException {
        // Ignore when the native channel is unavailable in widget tests.
      }
    });
  }

  Future<void> onAppResumed() {
    if (!isSupported) return Future<void>.value();
    return enqueue(() async {
      try {
        updateStatus(await _channel.getStatus());
      } on MissingPluginException {
        return;
      }
      if (!enabled) return;
      final rebuild = _onResumedRebuild;
      if (rebuild != null) {
        await rebuild();
      }
    });
  }

  Future<CourseReminderToggleResult> setEnabled(bool value) async {
    if (!isSupported) return CourseReminderToggleResult.failed;
    var outcome = CourseReminderToggleResult.failed;
    await enqueue(() async {
      if (value) {
        try {
          await AppNotificationService.instance.requestPermission();
        } catch (_) {
          // The native status below combines app and course-channel settings.
        }
        final readiness = await _channel.getStatus();
        updateStatus(readiness);
        if (!readiness.notificationsAllowed) {
          outcome = CourseReminderToggleResult.notificationsBlocked;
          return;
        }
        if (!await _prepareCalendarExport()) {
          outcome = CourseReminderToggleResult.legacyCalendarBlocked;
          return;
        }
      }
      updateStatus(await _channel.setEnabled(value));
      if (value && enabled) {
        final publish = _onPublishRequested;
        if (publish != null) {
          await publish();
        }
      }
      outcome = CourseReminderToggleResult.updated;
    });
    return outcome;
  }

  Future<bool> _prepareCalendarExport() async {
    try {
      return await _calendarChannel.muteLegacyOwnedReminders();
    } on CalendarSyncException {
      return false;
    }
  }

  Future<void> enqueue(Future<void> Function() run) {
    _queue = _queue.then((_) => run()).catchError((Object error) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '课前提醒调度失败（${error.runtimeType}）',
      );
    });
    return _queue;
  }

  void updateStatus(CourseReminderStatus next) {
    final previous = _status;
    _status = next;
    if (previous.enabled != next.enabled ||
        previous.notificationsAllowed != next.notificationsAllowed ||
        previous.exactAlarmsAllowed != next.exactAlarmsAllowed ||
        previous.scheduledCount != next.scheduledCount ||
        previous.promotedNotificationsSupported !=
            next.promotedNotificationsSupported ||
        previous.promotedNotificationsAllowed !=
            next.promotedNotificationsAllowed) {
      notifyListeners();
    }
  }
}
