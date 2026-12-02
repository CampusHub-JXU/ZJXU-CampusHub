import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/app/calendar_event_projector.dart';
import 'package:jxu_campus_hub/app/course_reminder_coordinator.dart';

ProjectedCourseOccurrence occurrence(DateTime start, {int minutes = 20}) =>
    ProjectedCourseOccurrence(
      businessKey: 'term/course/week',
      title: '高等数学',
      location: 'A101',
      week: 1,
      weekday: 1,
      startLesson: 1,
      endLesson: 2,
      startTimeUtc: start,
      endTimeUtc: start.add(const Duration(hours: 1)),
      reminderMinutes: minutes,
    );

void main() {
  final now = DateTime.utc(2026, 9, 1, 1);
  final start = now.add(const Duration(days: 1));

  test('提醒提前量变化保留稳定 ID，换号或改时间生成新 ID', () {
    final original = buildCourseReminderSnapshot(
      occurrences: [occurrence(start)],
      scope: 'a',
      now: now,
    ).single;
    final changedLead = buildCourseReminderSnapshot(
      occurrences: [occurrence(start, minutes: 30)],
      scope: 'a',
      now: now,
    ).single;
    final changedOwner = buildCourseReminderSnapshot(
      occurrences: [occurrence(start)],
      scope: 'b',
      now: now,
    ).single;
    final changedStart = buildCourseReminderSnapshot(
      occurrences: [occurrence(start.add(const Duration(hours: 1)))],
      scope: 'a',
      now: now,
    ).single;

    expect(original.id, matches(r'^[0-9a-f]{64}$'));
    expect(original.id, changedLead.id);
    expect(original.id, isNot(changedOwner.id));
    expect(original.id, isNot(changedStart.id));
    expect(original.startMillis - original.triggerMillis, 20 * 60000);
    expect(changedLead.startMillis - changedLead.triggerMillis, 30 * 60000);
  });

  test('快照仅覆盖未来一周，同一投影的日历导出不附加提醒', () {
    final future = occurrence(start, minutes: 0);
    final reminders = buildCourseReminderSnapshot(
      occurrences: [
        occurrence(now.subtract(const Duration(minutes: 1))),
        future,
        occurrence(now.add(const Duration(days: 8))),
      ],
      scope: 'a',
      now: now,
    );

    expect(reminders.single.triggerMillis, start.millisecondsSinceEpoch);
    final exported = future.toEventDraft(
      opaqueId: '3f1a0c62-7c4a-4c8b-9a2e-6f0d5b7c1e42',
    );
    expect(exported.reminderMinutes, isNull);
    expect(exported.toChannelMap()['reminderMinutes'], isNull);
  });
}
