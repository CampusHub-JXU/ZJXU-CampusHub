package edu.zjxu.jxucampushub.platform.reminder

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

// Debug source set only. The shell can preview the real notification without scheduling a class.
class PreviewCourseReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (CourseReminderScheduler.status(context)["notificationsAllowed"] != true) return
        val now = System.currentTimeMillis()
        val preview = CourseReminderScheduler.Occurrence(
            id = "dev-preview",
            triggerMillis = now,
            startMillis = now + 5 * 60_000L,
            title = "线性代数 B",
            location = "铭德楼 240",
        )
        CourseReminderScheduler.post(context, preview, now)
    }
}
