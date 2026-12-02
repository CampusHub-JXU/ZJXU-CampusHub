import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/auth/zhengfang_auth.dart';
import '../core/calendar/calendar_reminder_settings.dart';
import '../core/calendar/calendar_sync_channel.dart';
import '../core/calendar/calendar_sync_models.dart';
import '../core/calendar/course_reminder_channel.dart';
import '../core/logging/app_logger.dart';
import '../core/notification/app_notification_service.dart';
import '../core/semester/current_term_resolver.dart';
import '../core/semester/semester_calendar.dart';
import '../core/system_surface/campus_data_change_bus.dart';
import '../features/schedule/schedule_service.dart';
import 'calendar_event_projector.dart';

export '../core/calendar/course_reminder_channel.dart'
    show CourseReminderStatus;

enum CourseReminderToggleResult {
  updated,

  /// Offer the existing legacy calendar cleanup entry when migration is blocked.
  legacyCalendarBlocked,

  failed,
}

String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// The ID is scoped to the account and changes when an occurrence is moved.
/// Changing the configured lead time keeps the same ID for cancellation.
List<CourseReminderOccurrence> buildCourseReminderSnapshot({
  required Iterable<ProjectedCourseOccurrence> occurrences,
  required String scope,
  required DateTime now,
}) {
  final start = now.millisecondsSinceEpoch;
  final end = now.add(const Duration(days: 7)).millisecondsSinceEpoch;
  return [
    for (final occurrence
        in occurrences
            .where((event) {
              return event.startMillis > start && event.startMillis <= end;
            })
            .take(256))
      CourseReminderOccurrence(
        id: _digest([scope, occurrence.businessKey, occurrence.startMillis]),
        triggerMillis:
            occurrence.startMillis -
            Duration(minutes: occurrence.reminderMinutes).inMilliseconds,
        startMillis: occurrence.startMillis,
        title: occurrence.title,
        location: occurrence.location,
      ),
  ];
}

/// The foreground app publishes trusted local schedule snapshots to Android.
/// Android owns the durable switch, alarms, and notification delivery.
class CourseReminderCoordinator extends ChangeNotifier {
  CourseReminderCoordinator._();

  static final instance = CourseReminderCoordinator._();

  final _channel = const CourseReminderChannel();
  final _calendarChannel = MethodChannelCalendarSyncChannel();
  final _settings = CalendarReminderSettings.instance;
  final _auth = ZhengfangAuth.instance;
  Future<void> _queue = Future.value();
  bool _started = false;
  bool _identityReady = false;
  String? _lastOwner;
  CourseReminderStatus _status = const CourseReminderStatus();

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  CourseReminderStatus get status => _status;
  bool get enabled => _status.enabled;

  void start() {
    if (_started || !isSupported) return;
    _started = true;
    _auth.addListener(_onAuthChanged);
    _settings.addListener(_requestSync);
    CampusDataChangeBus.instance.revision.addListener(_requestSync);
    SemesterCalendar.instance.semesterStartDate.addListener(_requestSync);
    onAppResumed();
  }

  /// Called once the cold-start local identity read completes, including logout.
  void onIdentityRestored() {
    if (!_started) return;
    _identityReady = true;
    _onAuthChanged();
  }

  void onAppResumed() {
    if (!_started) return;
    unawaited(
      _enqueue(() async {
        _updateStatus(await _channel.getStatus());
        if (!enabled) return;
        await _publish();
        _updateStatus(await _channel.rebuild());
      }),
    );
  }

  Future<CourseReminderToggleResult> setEnabled(bool value) async {
    if (!isSupported) return CourseReminderToggleResult.failed;
    var outcome = CourseReminderToggleResult.failed;
    await _enqueue(() async {
      if (value) {
        if (!await _prepareCalendarExport()) {
          outcome = CourseReminderToggleResult.legacyCalendarBlocked;
          return;
        }
        await AppNotificationService.instance.requestPermission();
      }
      _updateStatus(await _channel.setEnabled(value));
      if (value && enabled) await _publish();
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

  void _onAuthChanged() {
    final owner = _auth.verifiedStudentId;
    if (owner != null) _identityReady = true;
    final changed = owner != _lastOwner;
    _lastOwner = owner;
    if (changed) {
      // Capture each transition, including a logout followed immediately by re-login.
      final scope = owner == null
          ? null
          : _digest(['course-reminder-owner-v1', owner]);
      unawaited(
        _enqueue(() async {
          if (enabled) {
            _updateStatus(await _channel.replaceSnapshot(scope: scope));
          }
        }),
      );
    }
    _requestSync();
  }

  void _requestSync() {
    if (enabled) unawaited(_enqueue(_publish));
  }

  Future<void> _enqueue(Future<void> Function() run) {
    _queue = _queue.then((_) => run()).catchError((Object error) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '课前提醒调度失败（${error.runtimeType}）',
      );
    });
    return _queue;
  }

  Future<void> _publish() async {
    if (!enabled || !_identityReady) return;
    final owner = _auth.verifiedStudentId;
    if (owner == null) {
      _updateStatus(await _channel.replaceSnapshot(scope: null));
      return;
    }
    final scope = _digest(['course-reminder-owner-v1', owner]);
    final term = CurrentTermResolver.instance.knownCurrentTerm;
    List<CourseReminderOccurrence>? reminders;
    if (term != null) {
      final snapshot = ScheduleService.instance.preferredSnapshot(
        studentId: owner,
        termContext: term,
      );
      if (snapshot != null) {
        final now = DateTime.now();
        try {
          final occurrences = projectCurrentTermCalendarEvents(
            snapshot: snapshot,
            verifiedOwner: owner,
            confirmedCurrentTerm: term,
            semesterStartDate:
                SemesterCalendar.instance.semesterStartDate.value,
            now: now,
            reminderMinutes: _settings.reminderMinutes,
          );
          reminders = buildCourseReminderSnapshot(
            occurrences: occurrences,
            scope: scope,
            now: now,
          );
        } on CalendarProjectionException {
          // Keep the already bounded same-owner snapshot while a fresh one is unavailable.
        }
      }
    }
    _updateStatus(
      await _channel.replaceSnapshot(scope: scope, occurrences: reminders),
    );
  }

  void _updateStatus(CourseReminderStatus next) {
    final previous = _status;
    _status = next;
    if (previous.enabled != next.enabled ||
        previous.notificationsAllowed != next.notificationsAllowed ||
        previous.exactAlarmsAllowed != next.exactAlarmsAllowed ||
        previous.scheduledCount != next.scheduledCount) {
      notifyListeners();
    }
  }
}
