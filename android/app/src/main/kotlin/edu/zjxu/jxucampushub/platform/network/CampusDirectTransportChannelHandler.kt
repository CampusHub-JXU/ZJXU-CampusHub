package edu.zjxu.jxucampushub.platform.network

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/**
 * 校园物理直连传输层平台通道：
 * - 方法通道跑在 `BinaryMessenger.makeBackgroundTaskQueue()`，确保网络 I/O 与 DNS
 *   不阻塞主线程；
 * - 物理网络世代变化回调通过主线程通知 Dart 侧刷新快照并重评网络退避。
 *
 * 绑定为进程级单例，避免 `ForegroundMonitorService.retainedEngine` 跨 Activity 重建时
 * 出现重复 ConnectivityManager 回调注册。
 */
class CampusDirectTransportChannelHandler private constructor(
    context: Context,
) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val selector = CampusNetworkSelector(AndroidCampusNetworkProvider(context.applicationContext))
    private val httpClient = CampusDirectHttpClient(selector)

    @Volatile
    private var activeChannel: MethodChannel? = null

    private val generationListener: (CampusNetworkSnapshot) -> Unit = { snapshot ->
        mainHandler.post {
            runCatching {
                activeChannel?.invokeMethod(
                    "onNetworkGenerationChanged",
                    snapshot.toChannelMap(),
                )
            }
        }
    }

    init {
        selector.addGenerationListener(generationListener)
        selector.start()
    }

    fun register(messenger: BinaryMessenger) {
        val taskQueue = messenger.makeBackgroundTaskQueue()
        val channel = MethodChannel(
            messenger,
            CHANNEL_NAME,
            StandardMethodCodec.INSTANCE,
            taskQueue,
        )
        channel.setMethodCallHandler(this)
        activeChannel = channel
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "send" -> handleSend(call, result)
            "cancel" -> {
                val requestId = call.argument<String>("requestId")
                if (requestId.isNullOrBlank()) {
                    result.success(false)
                } else {
                    result.success(httpClient.cancel(requestId))
                }
            }
            "getNetworkSnapshot" -> {
                result.success(selector.currentSnapshot().toChannelMap())
            }
            "evictConnections" -> {
                httpClient.evictConnections()
                result.success(null)
            }
            "runDiagnostics" -> {
                try {
                    result.success(httpClient.runDiagnostics())
                } catch (error: Throwable) {
                    result.error(
                        "diagnostics_failed",
                        error.message ?: "诊断执行失败",
                        null,
                    )
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handleSend(call: MethodCall, result: MethodChannel.Result) {
        val requestId = call.argument<String>("requestId") ?: ""
        val method = call.argument<String>("method") ?: "GET"
        val url = call.argument<String>("url") ?: ""
        val rawHeaders = call.argument<Map<*, *>>("headers") ?: emptyMap<Any?, Any?>()
        val body = call.argument<ByteArray>("body")
        val connectTimeoutMs = (call.argument<Number>("connectTimeoutMs") ?: 15_000).toInt()
        val receiveTimeoutMs = (call.argument<Number>("receiveTimeoutMs") ?: 15_000).toInt()

        if (requestId.isBlank() || url.isBlank()) {
            result.error("invalid_args", "缺少 requestId 或 url", null)
            return
        }

        val parsedHeaders = linkedMapOf<String, List<String>>()
        for ((k, v) in rawHeaders) {
            val key = k?.toString()?.trim() ?: continue
            if (key.isEmpty()) continue
            val values = when (v) {
                is List<*> -> v.mapNotNull { it?.toString() }
                null -> emptyList()
                else -> listOf(v.toString())
            }
            if (values.isNotEmpty()) {
                parsedHeaders[key] = values
            }
        }

        try {
            val response = httpClient.send(
                CampusDirectRequest(
                    requestId = requestId,
                    method = method,
                    url = url,
                    headers = parsedHeaders,
                    body = body,
                    connectTimeoutMs = connectTimeoutMs,
                    receiveTimeoutMs = receiveTimeoutMs,
                ),
            )
            result.success(response.toChannelMap())
        } catch (transportError: CampusDirectTransportException) {
            result.error(
                transportError.code,
                transportError.message,
                transportError.toDetailsMap(),
            )
        } catch (illegal: IllegalArgumentException) {
            result.error("invalid_args", illegal.message ?: "非法请求参数", null)
        } catch (other: Throwable) {
            result.error(
                CampusDirectHttpClient.ERROR_CONNECT_FAILED,
                other.message ?: "直连请求失败",
                null,
            )
        }
    }

    companion object {
        const val CHANNEL_NAME = "edu.zjxu.jxucampushub/campus_network"

        @Volatile
        private var instance: CampusDirectTransportChannelHandler? = null

        fun get(context: Context): CampusDirectTransportChannelHandler {
            return instance ?: synchronized(this) {
                instance ?: CampusDirectTransportChannelHandler(context.applicationContext).also {
                    instance = it
                }
            }
        }
    }
}
