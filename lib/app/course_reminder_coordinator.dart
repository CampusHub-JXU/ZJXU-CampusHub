import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/auth/zhengfang_auth.dart';
import '../core/calendar/calendar_reminder_settings.dart';
import '../core/calendar/course_reminder_channel.dart';
import '../core/calendar/course_reminder_control.dart';
import '../core/semester/term_repository.dart';
import '../core/semester/semester_calendar.dart';
import '../core/system_surface/domain_event_bus.dart';
import '../features/schedule/schedule_service.dart';
import 'calendar_event_projector.dart';

export '../core/calendar/course_reminder_channel.dart'
    show CourseReminderStatus;
export '../core/calendar/course_reminder_control.dart'
    show CourseReminderToggleResult;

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
  CourseReminderCoordinator._() {
    _control.addListener(notifyListeners);
  }

  static final instance = CourseReminderCoordinator._();

  final _control = CourseReminderControl.instance;
  final _channel = const CourseReminderChannel();
  final _settings = CalendarReminderSettings.instance;
  final _auth = ZhengfangAuth.instance;
  bool _started = false;
  bool _identityReady = false;
  String? _lastOwner;

  bool get isSupported => _control.isSupported;
  CourseReminderStatus get status => _control.status;
  bool get enabled => _control.enabled;

  void start() {
    if (_started || !isSupported) return;
    _started = true;
    _control.attachCoordinatorHooks(
      onPublishRequested: _publish,
      onResumedRebuild: () async {
        await _publish();
        _control.updateStatus(await _channel.rebuild());
      },
    );
    _auth.addListener(_onAuthChanged);
    _settings.addListener(_requestSync);
    DomainEventBus.instance
        .revision(CampusDomain.schedule)
        .addListener(_requestSync);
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
    unawaited(_control.onAppResumed());
  }

  Future<CourseReminderToggleResult> setEnabled(bool value) =>
      _control.setEnabled(value);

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
        _control.enqueue(() async {
          if (enabled) {
            _control.updateStatus(await _channel.replaceSnapshot(scope: scope));
          }
        }),
      );
    }
    _requestSync();
  }

  void _requestSync() {
    if (enabled) unawaited(_control.enqueue(_publish));
  }

  Future<void> _publish() async {
    if (!enabled || !_identityReady) return;
    final owner = _auth.verifiedStudentId;
    if (owner == null) {
      _control.updateStatus(await _channel.replaceSnapshot(scope: null));
      return;
    }
    final scope = _digest(['course-reminder-owner-v1', owner]);
    final term = TermRepository.instance.confirmedTerm;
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
    _control.updateStatus(
      await _channel.replaceSnapshot(scope: scope, occurrences: reminders),
    );
  }
}
