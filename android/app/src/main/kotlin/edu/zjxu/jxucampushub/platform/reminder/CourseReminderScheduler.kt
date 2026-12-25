package edu.zjxu.jxucampushub.platform.reminder

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import android.util.Log
import edu.zjxu.jxucampushub.R
import java.io.File
import java.io.FileNotFoundException
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

internal object CourseReminderScheduler {
    private const val TAG = "CourseReminder"
    const val ACTION_FIRE = "edu.zjxu.jxucampushub.COURSE_REMINDER"
    const val ACTION_REFRESH = "edu.zjxu.jxucampushub.REFRESH_COURSE_REMINDER"
    private const val CHANNEL_ID = "course_reminders"
    private const val EXTRA_TRIGGER = "triggerMillis"
    private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"
    private const val NOTIFICATION_ID = 1
    private const val START_GRACE_MILLIS = 5 * 60_000L
    const val MAX_OCCURRENCES = 256
    val digestPattern = Regex("[0-9a-f]{64}")

    // Both receiver and channel operations use one queue so a stale delivery cannot race a revoke.
    val executor = Executors.newSingleThreadExecutor()

    data class Occurrence(
        val id: String,
        val triggerMillis: Long,
        val startMillis: Long,
        val title: String,
        val location: String,
    ) {
        val deadlineMillis: Long
            get() = if (triggerMillis == startMillis) startMillis + START_GRACE_MILLIS else startMillis

        fun json() = JSONObject()
            .put("id", id)
            .put("triggerMillis", triggerMillis)
            .put("startMillis", startMillis)
            .put("title", title)
            .put("location", location)
    }

    private data class State(
        val enabled: Boolean = false,
        val scope: String? = null,
        val occurrences: List<Occurrence> = emptyList(),
        val delivered: Set<String> = emptySet(),
    )

    fun status(context: Context): Map<String, Any> {
        val state = read(context)
        val notificationsAllowed = notificationsAllowed(context)
        val now = System.currentTimeMillis()
        return mapOf(
            "enabled" to state.enabled,
            "notificationsAllowed" to notificationsAllowed,
            "exactAlarmsAllowed" to canScheduleExact(alarms(context)),
            "scheduledCount" to if (state.enabled && notificationsAllowed) {
                state.occurrences.count { it.triggerMillis > now && it.id !in state.delivered }
            } else 0,
            "promotedNotificationsSupported" to (Build.VERSION.SDK_INT >= 36),
            "promotedNotificationsAllowed" to canPostPromotedNotifications(context),
        )
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        val old = read(context)
        if (old.enabled == enabled) return
        apply(context, old, State(enabled = enabled))
    }

    fun replaceSnapshot(context: Context, scope: String?, occurrences: List<Occurrence>?) {
        val old = read(context)
        if (!old.enabled) return
        val next = when {
            scope == null -> State(enabled = true)
            scope == old.scope && occurrences == null -> old
            else -> State(
                enabled = true,
                scope = scope,
                occurrences = occurrences.orEmpty(),
                delivered = if (scope == old.scope) old.delivered else emptySet(),
            )
        }
        apply(context, old, next)
    }

    private fun apply(context: Context, old: State, next: State) {
        // Write first: even a broadcast already queued for an obsolete ID then fails validation.
        if (next == old) return
        write(context, next)
        val nextIds = next.occurrences.associateBy { it.id }
        for (occurrence in old.occurrences) {
            val replacement = nextIds[occurrence.id]
            if (replacement == null || replacement.triggerMillis != occurrence.triggerMillis) {
                cancel(context, occurrence.id)
                notifications(context).cancel(occurrence.id, NOTIFICATION_ID)
            }
        }
        schedule(context, next)
    }

    fun rebuild(context: Context) = schedule(context, read(context))

    private fun schedule(context: Context, state: State) {
        if (!state.enabled || !notificationsAllowed(context)) return
        val now = System.currentTimeMillis()
        val alarms = alarms(context)
        var exact = canScheduleExact(alarms)
        for (occurrence in state.occurrences) {
            if (occurrence.triggerMillis <= now || occurrence.id in state.delivered) continue
            val pending = PendingIntent.getBroadcast(
                context, 0, alarmIntent(context, occurrence.id)
                    .putExtra(EXTRA_TRIGGER, occurrence.triggerMillis),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            if (exact) {
                try {
                    alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, occurrence.triggerMillis, pending)
                    continue
                } catch (_: SecurityException) {
                    // Special access can change after canScheduleExactAlarms().
                    exact = false
                }
            }
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, occurrence.triggerMillis, pending)
        }
    }

    fun deliver(context: Context, intent: Intent) {
        val id = intent.data?.lastPathSegment ?: return
        val state = read(context)
        if (!state.enabled || id in state.delivered || !notificationsAllowed(context)) return
        val occurrence = state.occurrences.firstOrNull { it.id == id } ?: return
        val trigger = intent.getLongExtra(EXTRA_TRIGGER, -1L)
        val now = System.currentTimeMillis()
        if (trigger != occurrence.triggerMillis || now < trigger || now >= occurrence.deadlineMillis) return

        val delivered = state.delivered.toList() + id
        write(context, state.copy(delivered = delivered.takeLast(MAX_OCCURRENCES).toSet()))
        post(context, occurrence, now)
    }

    // HyperOS reserves the left side of a standard Live Update for the small icon.
    @android.annotation.TargetApi(28)
    private fun courseLabel(text: String): Icon {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 104f
            typeface = Typeface.create(Typeface.DEFAULT, 600, false)
            textAlign = Paint.Align.CENTER
        }
        val width = (paint.measureText(text).toInt() + 12).coerceAtLeast(128)
        val image = Bitmap.createBitmap(width, 128, Bitmap.Config.ARGB_8888)
        Canvas(image).drawText(text, width / 2f, 64f - (paint.ascent() + paint.descent()) / 2, paint)
        return Icon.createWithBitmap(image)
    }

    internal fun post(context: Context, occurrence: Occurrence, now: Long) {
        val id = occurrence.id
        val manager = notifications(context)
        val hasCountdown = occurrence.startMillis > now
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setDefaults(Notification.DEFAULT_ALL)
        }
        val copy = courseReminderCopy(occurrence.title, occurrence.location, occurrence.startMillis, now)
        val live = hasCountdown && canPostPromotedNotifications(context)
        val split = live && Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true)
        val summary = if (split) copy.remaining else copy.chip
        builder.setSmallIcon(R.drawable.ic_course_reminder)
            .setCategory(Notification.CATEGORY_REMINDER)
            .setContentTitle(if (live) summary else copy.title)
            .setContentText(if (live) copy.title else copy.details)
            .setStyle(Notification.BigTextStyle().setBigContentTitle(copy.title).bigText(copy.details))
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            builder.setTimeoutAfter((occurrence.deadlineMillis - now).coerceAtLeast(1L))
        }
        if (Build.VERSION.SDK_INT >= 36 && live) {
            builder.setOngoing(true)
                .setShortCriticalText(summary)
                .addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true) })
            if (split) builder.setSmallIcon(courseLabel(copy.shortTitle))
        }
        context.packageManager.getLaunchIntentForPackage(context.packageName)?.let { launch ->
            builder.setContentIntent(PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE))
        }
        manager.notify(id, NOTIFICATION_ID, builder.build())
        if (live && copy.nextUpdate != null) {
            // Non-wakeup: skip missed minutes while asleep and recompute on delivery.
            val intent = alarmIntent(context, id).setAction(ACTION_REFRESH)
                .putExtra("start", occurrence.startMillis)
                .putExtra("displayed", summary)
                .putExtra("title", occurrence.title)
                .putExtra("location", occurrence.location)
            val pending = PendingIntent.getBroadcast(
                context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val alarm = alarms(context)
            if (canScheduleExact(alarm)) {
                try {
                    alarm.setExact(AlarmManager.RTC, copy.nextUpdate, pending)
                    return
                } catch (_: SecurityException) {
                    // Access can change between checking and scheduling.
                }
            }
            alarm.set(AlarmManager.RTC, copy.nextUpdate, pending)
            // Android can batch inexact alarms. While alive, update at the boundary without waking the phone.
            val app = context.applicationContext
            Handler(Looper.getMainLooper()).postDelayed({
                executor.execute {
                    try {
                        refresh(app, intent)
                    } catch (error: Exception) {
                        Log.w(TAG, "Refresh failed: ${error.javaClass.simpleName}")
                    }
                }
            }, copy.nextUpdate - now)
        }
    }

    fun refresh(context: Context, intent: Intent) {
        val id = intent.data?.lastPathSegment ?: return
        val start = intent.getLongExtra("start", 0L)
        val now = System.currentTimeMillis()
        if (now >= start || !notificationsAllowed(context)) return
        // Dismissed, revoked or superseded notifications must not reappear.
        val active = notifications(context).activeNotifications.firstOrNull { it.tag == id && it.id == NOTIFICATION_ID } ?: return
        if (active.notification.extras.getString(Notification.EXTRA_TITLE) != intent.getStringExtra("displayed")) return
        post(context, Occurrence(id, now, start,
            intent.getStringExtra("title") ?: return, intent.getStringExtra("location") ?: return), now)
    }

    private fun cancel(context: Context, id: String) {
        val pending = PendingIntent.getBroadcast(
            context, 0, alarmIntent(context, id),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        ) ?: return
        alarms(context).cancel(pending)
        pending.cancel()
    }

    private fun alarmIntent(context: Context, id: String) =
        Intent(context, CourseReminderReceiver::class.java).setAction(ACTION_FIRE)
            .setData(Uri.Builder().scheme("campushub-reminder").authority(context.packageName).appendPath(id).build())

    private fun alarms(context: Context) = context.getSystemService(AlarmManager::class.java)
    private fun notifications(context: Context) = context.getSystemService(NotificationManager::class.java)

    private fun canScheduleExact(alarms: AlarmManager) =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()

    private fun canPostPromotedNotifications(context: Context): Boolean =
        Build.VERSION.SDK_INT >= 36 && notifications(context).canPostPromotedNotifications()

    private fun notificationsAllowed(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        val manager = notifications(context)
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL_ID, "课前提醒", NotificationManager.IMPORTANCE_HIGH))
        }
        return manager.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun file(context: Context) = AtomicFile(File(context.noBackupFilesDir, "course_reminders_v1.json"))

    private fun read(context: Context): State = try {
        val json = JSONObject(String(file(context).readFully(), Charsets.UTF_8))
        val entries = json.getJSONArray("occurrences")
        val delivered = json.getJSONArray("delivered")
        State(
            enabled = json.getBoolean("enabled"),
            scope = json.optString("scope").ifBlank { null },
            occurrences = List(entries.length()) { index ->
                val entry = entries.getJSONObject(index)
                Occurrence(
                    entry.getString("id"), entry.getLong("triggerMillis"), entry.getLong("startMillis"),
                    entry.getString("title"), entry.getString("location"),
                )
            },
            delivered = List(delivered.length(), delivered::getString).toSet(),
        )
    } catch (_: FileNotFoundException) {
        State()
    } catch (error: Exception) {
        Log.w(TAG, "Snapshot unavailable: ${error.javaClass.simpleName}")
        State()
    }

    private fun write(context: Context, state: State) {
        val target = file(context)
        val json = JSONObject()
            .put("enabled", state.enabled)
            .put("scope", state.scope.orEmpty())
            .put("occurrences", JSONArray(state.occurrences.map { it.json() }))
            .put("delivered", JSONArray(state.delivered))
        val stream = target.startWrite()
        try {
            stream.write(json.toString().toByteArray(Charsets.UTF_8))
            target.finishWrite(stream)
        } catch (error: Exception) {
            target.failWrite(stream)
            throw error
        }
    }
}

class CourseReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val result = goAsync()
        val application = context.applicationContext
        CourseReminderScheduler.executor.execute {
            try {
                when (intent.action) {
                    CourseReminderScheduler.ACTION_REFRESH -> CourseReminderScheduler.refresh(application, intent)
                    CourseReminderScheduler.ACTION_FIRE -> CourseReminderScheduler.deliver(application, intent)
                    Intent.ACTION_BOOT_COMPLETED,
                    Intent.ACTION_MY_PACKAGE_REPLACED,
                    Intent.ACTION_TIME_CHANGED,
                    Intent.ACTION_TIMEZONE_CHANGED,
                    AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED,
                    -> CourseReminderScheduler.rebuild(application)
                }
            } catch (error: Exception) {
                Log.w("CourseReminder", "Broadcast failed: ${error.javaClass.simpleName}")
            } finally {
                result.finish()
            }
        }
    }
}
