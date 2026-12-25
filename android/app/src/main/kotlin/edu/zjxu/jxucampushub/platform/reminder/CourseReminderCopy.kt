package edu.zjxu.jxucampushub.platform.reminder

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal data class CourseReminderCopy(
    val phase: String,
    val title: String,
    val compact: String,
    val expanded: String,
)

// Relative time belongs to the system chronometer, so the text never goes stale.
internal fun courseReminderCopy(
    title: String,
    location: String,
    startMillis: Long,
    now: Long,
    zone: TimeZone = TimeZone.getDefault(),
): CourseReminderCopy {
    val clock = SimpleDateFormat("HH:mm", Locale.ROOT).apply { timeZone = zone }
    val start = clock.format(Date(startMillis))
    val room = location.trim().ifBlank { "地点待定" }
    return CourseReminderCopy(
        phase = if (now < startMillis) "课前提醒" else "已到上课时间",
        title = title.trim(),
        compact = "$start 开课  ·  $room",
        expanded = "上课时间　$start\n上课地点　$room",
    )
}
