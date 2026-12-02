package edu.zjxu.jxucampushub.platform.monitor

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import edu.zjxu.jxucampushub.MainActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/** User-enabled continuous availability monitoring on the authenticated engine. */
class ForegroundMonitorService : Service() {
    companion object {
        private const val CHANNEL = "second_classroom_rapid"
        private const val NOTIFICATION = 845200
        private const val STOP = "campushub.monitor.STOP"
        private const val HEARTBEAT_TIMEOUT = 60_000L
        private const val WAKE_LEASE = 120_000L
        // Reuse the engine when the Activity is recreated, including after stop.
        // Process death / force-stop is not a supported automatic restart path.
        var retainedEngine: FlutterEngine? = null
            private set
        private var bridge: MethodChannel? = null
        private var runningLease = 0L
        private var lastHeartbeat = 0L

        fun permitted(context: Context): Boolean =
            context.getSystemService(NotificationManager::class.java).areNotificationsEnabled() &&
                context.getSystemService(PowerManager::class.java)
                    .isIgnoringBatteryOptimizations(context.packageName)

        fun register(activity: MainActivity, engine: FlutterEngine) {
            val host = WeakReference(activity)
            val context = activity.applicationContext
            bridge = MethodChannel(engine.dartExecutor.binaryMessenger, "campushub/foreground_monitor").apply {
                setMethodCallHandler { call, result ->
                    val lease = (call.arguments as? Number)?.toLong() ?: 0L
                    when (call.method) {
                        "start" -> {
                            if (lease <= 0L || host.get()?.hasWindowFocus() != true || !permitted(context)) {
                                result.error("permission", "请先开启通知和电池优化豁免，再返回应用开启", null)
                            } else if (runningLease != 0L) {
                                result.success(runningLease == lease)
                            } else {
                                try {
                                    retainedEngine = engine
                                    runningLease = lease
                                    lastHeartbeat = SystemClock.elapsedRealtime()
                                    val intent = Intent(context, ForegroundMonitorService::class.java).putExtra("lease", lease)
                                    if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                                    else context.startService(intent)
                                    result.success(true)
                                } catch (_: Exception) {
                                    runningLease = 0L
                                    result.error("start", "系统未允许启动后台监测服务", null)
                                }
                            }
                        }
                        "heartbeat" -> {
                            if (runningLease == lease && lease != 0L) {
                                if (!permitted(context)) {
                                    runningLease = 0L
                                    context.stopService(Intent(context, ForegroundMonitorService::class.java))
                                } else lastHeartbeat = SystemClock.elapsedRealtime()
                            }
                            result.success(lease != 0L && runningLease == lease)
                        }
                        "stop" -> {
                            if (lease != 0L && runningLease == lease) {
                                runningLease = 0L
                                context.stopService(Intent(context, ForegroundMonitorService::class.java))
                            }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var activeLease = 0L
    private val watchdog = object : Runnable {
        override fun run() {
            if (activeLease != runningLease || SystemClock.elapsedRealtime() - lastHeartbeat >= HEARTBEAT_TIMEOUT ||
                !permitted(this@ForegroundMonitorService)) {
                stopSelf()
            } else {
                // A dead/hung Dart engine cannot leave an indefinite orphan lock.
                wakeLock?.let { if (it.isHeld) it.release(); it.acquire(WAKE_LEASE) }
                handler.postDelayed(this, 20_000)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val lease = intent?.getLongExtra("lease", 0L) ?: 0L
        if (intent?.action == STOP) {
            if (lease == activeLease) stopSelf()
            return START_NOT_STICKY
        }
        if (lease == 0L || lease != runningLease || retainedEngine == null || !permitted(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (activeLease == lease) return START_NOT_STICKY
        activeLease = lease
        try {
            val manager = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "第二课堂后台监测", NotificationManager.IMPORTANCE_LOW).apply {
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                },
            )
            val immutable = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val stop = PendingIntent.getService(this, 1,
                Intent(this, ForegroundMonitorService::class.java).setAction(STOP).putExtra("lease", lease), immutable)
            val open = PendingIntent.getActivity(this, 2,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), immutable)
            val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL)
                else @Suppress("DEPRECATION") Notification.Builder(this)
            val notification = builder.setSmallIcon(android.R.drawable.ic_popup_sync)
                .setContentTitle("第二课堂后台监测已开启")
                .setContentText("持续关注关键词活动，约每 25 秒检查并尝试报名")
                .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .addAction(Notification.Action.Builder(null, "关闭监测", stop).build()).build()
            // This is an explicit continuous availability watch, not a finite
            // data transfer. Its special-use subtype is declared in the manifest.
            if (Build.VERSION.SDK_INT >= 34) startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            else startForeground(NOTIFICATION, notification)
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "CampusHub:activityMonitor")
                .apply { setReferenceCounted(false); acquire(WAKE_LEASE) }
            handler.postDelayed(watchdog, 20_000)
        } catch (_: Exception) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf() }

    override fun onDestroy() {
        if (runningLease == activeLease) runningLease = 0L
        handler.removeCallbacks(watchdog)
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        bridge?.invokeMethod("stopped", activeLease)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
