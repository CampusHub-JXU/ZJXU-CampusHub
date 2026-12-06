import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class CourseReminderStatus {
  const CourseReminderStatus({
    this.enabled = false,
    this.notificationsAllowed = false,
    this.exactAlarmsAllowed = false,
    this.scheduledCount = 0,
    this.promotedNotificationsSupported = false,
    this.promotedNotificationsAllowed = false,
  });

  final bool enabled;
  final bool notificationsAllowed;
  final bool exactAlarmsAllowed;
  final int scheduledCount;
  final bool promotedNotificationsSupported;
  final bool promotedNotificationsAllowed;
}

@immutable
class CourseReminderOccurrence {
  const CourseReminderOccurrence({
    required this.id,
    required this.triggerMillis,
    required this.startMillis,
    required this.title,
    required this.location,
  });

  final String id;
  final int triggerMillis;
  final int startMillis;
  final String title;
  final String location;

  Map<String, Object> toMap() => {
    'id': id,
    'triggerMillis': triggerMillis,
    'startMillis': startMillis,
    'title': title,
    'location': location,
  };
}

class CourseReminderChannel {
  const CourseReminderChannel();

  static const channelName = 'edu.zjxu.jxucampushub/course_reminders';
  static const notificationChannelId = 'course_reminders';
  static const _channel = MethodChannel(channelName);

  Future<CourseReminderStatus> getStatus() => _invoke('getStatus');

  Future<CourseReminderStatus> setEnabled(bool value) =>
      _invoke('setEnabled', {'enabled': value});

  /// A null scope clears all occurrences. A null list keeps the prior snapshot
  /// only if its scope still matches. An empty list replaces the snapshot.
  Future<CourseReminderStatus> replaceSnapshot({
    required String? scope,
    List<CourseReminderOccurrence>? occurrences,
  }) => _invoke('replaceSnapshot', {
    'scope': scope,
    'occurrences': occurrences?.map((item) => item.toMap()).toList(),
  });

  Future<CourseReminderStatus> rebuild() => _invoke('rebuild');

  Future<CourseReminderStatus> _invoke(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final result = await _channel.invokeMapMethod<String, Object?>(
      method,
      arguments,
    );
    if (result case {
      'enabled': final bool enabled,
      'notificationsAllowed': final bool notificationsAllowed,
      'exactAlarmsAllowed': final bool exactAlarmsAllowed,
      'scheduledCount': final int scheduledCount,
    }) {
      return CourseReminderStatus(
        enabled: enabled,
        notificationsAllowed: notificationsAllowed,
        exactAlarmsAllowed: exactAlarmsAllowed,
        scheduledCount: scheduledCount,
        promotedNotificationsSupported:
            result['promotedNotificationsSupported'] as bool? ?? false,
        promotedNotificationsAllowed:
            result['promotedNotificationsAllowed'] as bool? ?? false,
      );
    }
    throw const FormatException('Invalid course reminder status');
  }
}
