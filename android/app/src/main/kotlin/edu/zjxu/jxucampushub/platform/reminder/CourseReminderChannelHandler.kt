package edu.zjxu.jxucampushub.platform.reminder

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class CourseReminderChannelHandler(context: Context) {
    private val application = context.applicationContext

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "edu.zjxu.jxucampushub/course_reminders")
            .setMethodCallHandler { call, result ->
                if (call.method !in METHODS) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                CourseReminderScheduler.executor.execute {
                    try {
                        when (call.method) {
                            "setEnabled" -> CourseReminderScheduler.setEnabled(
                                application, requireNotNull(call.argument<Boolean>("enabled")),
                            )
                            "replaceSnapshot" -> {
                                val scope = call.argument<String>("scope")
                                require(scope == null || CourseReminderScheduler.digestPattern.matches(scope))
                                val records = call.argument<List<Map<String, Any?>>>("occurrences")
                                require(records == null || records.size <= CourseReminderScheduler.MAX_OCCURRENCES)
                                val occurrences = records?.map(::readOccurrence)
                                require(occurrences == null || occurrences.distinctBy { it.id }.size == occurrences.size)
                                require(scope != null || occurrences.isNullOrEmpty())
                                CourseReminderScheduler.replaceSnapshot(application, scope, occurrences)
                            }
                            "rebuild" -> CourseReminderScheduler.rebuild(application)
                        }
                        result.success(CourseReminderScheduler.status(application))
                    } catch (_: IllegalArgumentException) {
                        result.error("invalid_args", "Invalid course reminder snapshot", null)
                    } catch (_: Exception) {
                        result.error("scheduler_unavailable", "Course reminder scheduler unavailable", null)
                    }
                }
            }
    }

    private fun readOccurrence(value: Map<String, Any?>): CourseReminderScheduler.Occurrence {
        val id = value["id"] as? String
        val title = value["title"] as? String
        val location = value["location"] as? String
        val trigger = (value["triggerMillis"] as? Number)?.toLong()
        val start = (value["startMillis"] as? Number)?.toLong()
        require(id != null && CourseReminderScheduler.digestPattern.matches(id))
        require(title != null && title.isNotBlank() && title.length <= 512)
        require(location != null && location.length <= 1024)
        require(trigger != null && start != null && trigger > 0 && start >= trigger && start < MAX_START_MILLIS)
        return CourseReminderScheduler.Occurrence(id, trigger, start, title, location)
    }

    private companion object {
        val METHODS = setOf("getStatus", "setEnabled", "replaceSnapshot", "rebuild")
        const val MAX_START_MILLIS = 4_200_000_000_000L
    }
}
