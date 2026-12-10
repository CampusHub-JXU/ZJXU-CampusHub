package edu.zjxu.jxucampushub.platform.webview

import android.webkit.CookieManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/**
 * Android WebView Cookie 持久化冲刷通道：
 * - 运行在 `BinaryMessenger.makeBackgroundTaskQueue()`，避免阻塞主线程；
 * - 显式调用 `CookieManager.flush()` 并通过 `hasCookies()` / `getCookie()`
 *   触发 Chromium Cookie 线程屏障，确保写入/删除在继续加载 WebView 前已完成。
 */
class WebViewCookieChannelHandler : MethodChannel.MethodCallHandler {
    fun register(messenger: BinaryMessenger): MethodChannel {
        val taskQueue = messenger.makeBackgroundTaskQueue()
        val channel = MethodChannel(
            messenger,
            CHANNEL_NAME,
            StandardMethodCodec.INSTANCE,
            taskQueue,
        )
        channel.setMethodCallHandler(this)
        return channel
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "flush" -> handleFlush(call, result)
            else -> result.notImplemented()
        }
    }

    private fun handleFlush(call: MethodCall, result: MethodChannel.Result) {
        val manager = getCookieManagerSafely()
        if (manager == null) {
            result.success(false)
            return
        }

        val rawUrls = call.argument<List<*>>("urls") ?: emptyList<Any?>()
        val probeUrls = rawUrls.mapNotNull { item ->
            val value = item?.toString()?.trim()
            if (value.isNullOrEmpty()) null else value
        }

        try {
            manager.flush()
            // `hasCookies()` / `getCookie(url)` 会等待 Chromium Cookie 线程处理完
            // 先前排队的 `setCookie` 与 `flush` 任务后再返回。
            manager.hasCookies()
            for (url in probeUrls) {
                manager.getCookie(url)
            }
            result.success(true)
        } catch (error: Throwable) {
            result.error(
                "cookie_flush_failed",
                error.message ?: "WebView Cookie flush failed",
                null,
            )
        }
    }

    private fun getCookieManagerSafely(): CookieManager? {
        return try {
            CookieManager.getInstance()
        } catch (_: IllegalArgumentException) {
            null
        } catch (error: Exception) {
            val className = error.javaClass.canonicalName
            if (className == "android.webkit.WebViewFactory.MissingWebViewPackageException") {
                null
            } else {
                throw error
            }
        }
    }

    companion object {
        const val CHANNEL_NAME = "edu.zjxu.jxucampushub/webview_cookie"
    }
}
