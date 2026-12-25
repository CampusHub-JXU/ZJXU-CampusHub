package edu.zjxu.jxucampushub.platform.reminder

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal data class CourseReminderCopy(
    val shortTitle: String,
    val remaining: String,
    val chip: String,
    val title: String,
    val details: String,
    val nextUpdate: Long?,
)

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
    val minutes = (startMillis - now + 59_999L) / 60_000L
    val course = title.trim()
    val shortName = course.substring(0, course.offsetByCodePoints(0, minOf(4, course.codePointCount(0, course.length)))).trimEnd()
    return CourseReminderCopy(
        shortTitle = shortName,
        chip = if (minutes > 1) "$shortName·${minutes}分钟" else "即将上课",
        remaining = when {
            now >= startMillis -> "已到上课时间"
            minutes <= 1 -> "即将上课"
            else -> "${minutes}分钟"
        },
        title = course,
        details = "$start  ·  $room",
        nextUpdate = if (minutes > 1) startMillis - (minutes - 1) * 60_000L else null,
    )
}
