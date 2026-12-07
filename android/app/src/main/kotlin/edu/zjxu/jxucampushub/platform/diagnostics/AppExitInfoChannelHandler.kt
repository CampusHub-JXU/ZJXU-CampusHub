package edu.zjxu.jxucampushub.platform.diagnostics

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/**
 * 读取 Android 11+ (API 30+) 上次进程退出的 [ApplicationExitInfo]。
 *
 * 运行在 `BinaryMessenger.makeBackgroundTaskQueue()`，避免启动期系统 IPC
 * 阻塞主线程；仅在本机返回原因码 / 重要性 / 进程名 / 时间戳等结构化诊断字段，
 * 不包含任何业务凭据。
 */
class AppExitInfoChannelHandler(
    private val context: Context,
) : MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext

    fun register(messenger: BinaryMessenger) {
        val taskQueue = messenger.makeBackgroundTaskQueue()
        val channel = MethodChannel(
            messenger,
            CHANNEL_NAME,
            StandardMethodCodec.INSTANCE,
            taskQueue,
        )
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            METHOD_GET_LATEST_EXIT_INFO -> handleGetLatestExitInfo(result)
            else -> result.notImplemented()
        }
    }

    private fun handleGetLatestExitInfo(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.success(null)
            return
        }

        try {
            result.success(readLatestExitInfoApi30())
        } catch (error: Throwable) {
            result.error(
                "exit_info_failed",
                error.javaClass.simpleName,
                null,
            )
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun readLatestExitInfoApi30(): Map<String, Any?>? {
        val activityManager =
            appContext.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                ?: return null
        val reasons =
            activityManager.getHistoricalProcessExitReasons(appContext.packageName, 0, 5)
        if (reasons.isEmpty()) return null

        val info =
            reasons.firstOrNull { it.processName == appContext.packageName }
                ?: reasons.first()

        return mapOf(
            "reasonCode" to info.reason,
            "reason" to mapReason(info.reason),
            "status" to info.status,
            "importanceCode" to info.importance,
            "importance" to mapImportance(info.importance),
            "description" to info.description?.take(MAX_DESCRIPTION_CHARS),
            "processName" to info.processName,
            "pid" to info.pid,
            "timestampMs" to info.timestamp,
            "pssKb" to info.pss,
            "rssKb" to info.rss,
        )
    }

    companion object {
        const val CHANNEL_NAME = "edu.zjxu.jxucampushub/app_exit_info"
        private const val METHOD_GET_LATEST_EXIT_INFO = "getLatestExitInfo"
        private const val MAX_DESCRIPTION_CHARS = 256

        internal fun mapReason(reason: Int): String =
            when (reason) {
                ApplicationExitInfo.REASON_EXIT_SELF -> "EXIT_SELF"
                ApplicationExitInfo.REASON_SIGNALED -> "SIGNALED"
                ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
                ApplicationExitInfo.REASON_CRASH -> "CRASH"
                ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH_NATIVE"
                ApplicationExitInfo.REASON_ANR -> "ANR"
                ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
                ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
                ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
                ApplicationExitInfo.REASON_USER_REQUESTED -> "USER_REQUESTED"
                ApplicationExitInfo.REASON_USER_STOPPED -> "USER_STOPPED"
                ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
                ApplicationExitInfo.REASON_OTHER -> "OTHER"
                14 -> "FREEZER"
                15 -> "PACKAGE_STATE_CHANGE"
                16 -> "PACKAGE_UPDATED"
                ApplicationExitInfo.REASON_UNKNOWN -> "UNKNOWN"
                else -> "REASON_$reason"
            }

        internal fun mapImportance(importance: Int): String =
            when (importance) {
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND -> "FOREGROUND"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE -> "FOREGROUND_SERVICE"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_TOP_SLEEPING -> "TOP_SLEEPING"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE -> "VISIBLE"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_PERCEPTIBLE -> "PERCEPTIBLE"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_CANT_SAVE_STATE -> "CANT_SAVE_STATE"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_SERVICE -> "SERVICE"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_CACHED -> "CACHED"
                ActivityManager.RunningAppProcessInfo.IMPORTANCE_GONE -> "GONE"
                else -> "IMPORTANCE_$importance"
            }
    }
}
