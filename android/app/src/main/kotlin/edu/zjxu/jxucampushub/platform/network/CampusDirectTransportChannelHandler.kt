package edu.zjxu.jxucampushub.platform.network

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.util.IdentityHashMap
import java.util.concurrent.atomic.AtomicBoolean

class CampusDirectTransportChannelHandler internal constructor(
    private val selector: CampusNetworkSelector,
    private val httpClient: CampusDirectHttpClient,
    private val postToMain: (() -> Unit) -> Unit,
    private val diagnosticTargets: List<String> = CampusDirectHttpClient.DEFAULT_DIAGNOSTIC_TARGETS,
) {
    private class EngineSession(val channel: MethodChannel) {
        val transport = CampusDirectHttpClient.Session()
        val detached = AtomicBoolean(false)
    }

    // Flutter registration, notification, and teardown run on the platform thread.
    private val sessions = IdentityHashMap<BinaryMessenger, EngineSession>()

    init {
        selector.addSnapshotListener {
            postToMain {
                val snapshot = selector.currentSnapshot().toChannelMap()
                sessions.values.forEach { session ->
                    runCatching { session.channel.invokeMethod("onNetworkGenerationChanged", snapshot) }
                }
            }
        }
        selector.start()
    }

    fun register(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger
        if (!register(messenger)) return
        engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
            override fun onPreEngineRestart() = Unit
            override fun onEngineWillDestroy() = unregister(messenger)
        })
    }

    internal fun register(messenger: BinaryMessenger): Boolean {
        if (sessions.containsKey(messenger)) return false
        val channel = MethodChannel(
            messenger, CHANNEL_NAME, StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue(),
        )
        val session = EngineSession(channel)
        sessions[messenger] = session
        channel.setMethodCallHandler { call, delegate ->
            if (!session.detached.get()) {
                val result = SingleReplyResult(delegate, postToMain, session.detached)
                try {
                    onMethodCall(session, call, result)
                } catch (_: IllegalArgumentException) {
                    result.error("invalid_args", "非法请求参数", null)
                } catch (_: ClassCastException) {
                    result.error("invalid_args", "非法请求参数", null)
                }
            }
        }
        return true
    }

    internal fun unregister(messenger: BinaryMessenger) {
        val session = sessions.remove(messenger) ?: return
        session.detached.set(true)
        session.channel.setMethodCallHandler(null)
        httpClient.cancelForSession(session.transport)
    }

    private fun onMethodCall(session: EngineSession, call: MethodCall, result: SingleReplyResult) {
        when (call.method) {
            "send" -> handleSend(session, call, result)
            "cancel" -> {
                val requestId = call.argument<String>("requestId")
                result.success(requestId != null && isValidRequestId(requestId) && httpClient.cancel(session.transport, requestId))
            }
            "getNetworkSnapshot" -> result.success(selector.currentSnapshot().toChannelMap())
            "retireBeforeGeneration" -> {
                val generation = call.argument<Number>("generation")?.toLong()
                require(generation != null && generation in 1..selector.currentGeneration)
                httpClient.retireOlderThan(generation)
                result.success(null)
            }
            "runDiagnostics" -> httpClient.runDiagnosticsAsync(session.transport, diagnosticTargets) { response ->
                result.reply { delegate ->
                    response.fold({ diagnostic ->
                        val admitted = (diagnostic["snapshot"] as? Map<*, *>)?.get("generation")
                        val current = selector.currentSnapshot()
                        if (admitted == current.generation) {
                            delegate.success(diagnostic)
                        } else {
                            val stale = CampusDirectTransportException(
                                CampusDirectHttpClient.ERROR_GENERATION_CHANGED,
                                "诊断期间网络代际已变化", current.generation, current.transportType, current.vpnActive,
                                attemptedGeneration = (admitted as? Number)?.toLong(),
                            )
                            delegate.error(stale.code, stale.message, stale.toDetailsMap())
                        }
                    }) { error -> replyError(delegate, error, "diagnostics_failed", "诊断执行失败") }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handleSend(session: EngineSession, call: MethodCall, result: SingleReplyResult) {
        val requestId = call.argument<String>("requestId") ?: ""
        val method = call.argument<String>("method") ?: "GET"
        val url = call.argument<String>("url") ?: ""
        val rawHeaders = call.argument<Map<*, *>>("headers") ?: emptyMap<Any?, Any?>()
        val body = call.argument<ByteArray>("body")
        val connectTimeoutMs = (call.argument<Number>("connectTimeoutMs") ?: 15_000).toInt()
        val receiveTimeoutMs = (call.argument<Number>("receiveTimeoutMs") ?: 15_000).toInt()

        if (!isValidRequestId(requestId) || url.isBlank()) {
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

        val rawGeneration = call.argument<Any>("expectedGeneration")
        require(rawGeneration == null || rawGeneration is Long || rawGeneration is Int)
        val expectedGeneration = (rawGeneration as Number?)?.toLong()
        require(expectedGeneration == null || expectedGeneration >= 0)
        val traceId = call.argument<String>("traceId")
        require(traceId == null || isValidRequestId(traceId))
        httpClient.enqueueSend(
            session.transport,
            CampusDirectRequest(
                requestId, method, url, parsedHeaders, body, connectTimeoutMs, receiveTimeoutMs,
                expectedGeneration, traceId,
            ),
        ) { response ->
            result.reply { delegate ->
                val success = response.getOrNull()
                val error = response.exceptionOrNull()
                val fakeIp = (error as? CampusDirectTransportException)
                    ?.takeIf { it.code == CampusDirectHttpClient.ERROR_FAKE_IP_DETECTED }
                val generation = success?.networkGeneration ?: fakeIp?.generation
                val current = selector.currentSnapshot()
                when {
                    generation != null && generation != current.generation -> {
                        val stale = CampusDirectTransportException(
                            CampusDirectHttpClient.ERROR_GENERATION_CHANGED,
                            "底层网络代际已变化", current.generation, current.transportType, current.vpnActive,
                            requestHeadersStarted = success != null,
                            attemptedGeneration = generation,
                        )
                        delegate.error(stale.code, stale.message, stale.toDetailsMap())
                    }
                    success != null -> delegate.success(success.toChannelMap())
                    error != null -> replyError(delegate, error, CampusDirectHttpClient.ERROR_CONNECT_FAILED, "直连请求失败")
                }
            }
        }
    }

    private fun isValidRequestId(id: String?): Boolean = id != null && id.length <= 128 && id.isNotBlank()

    private fun replyError(result: MethodChannel.Result, error: Throwable, code: String, message: String) {
        when (error) {
            is CampusDirectTransportException -> result.error(error.code, error.message, error.toDetailsMap())
            is IllegalArgumentException -> result.error("invalid_args", "非法请求参数", null)
            else -> result.error(code, message, null)
        }
    }

    companion object {
        const val CHANNEL_NAME = "edu.zjxu.jxucampushub/campus_network"

        @Volatile
        private var instance: CampusDirectTransportChannelHandler? = null

        fun get(context: Context): CampusDirectTransportChannelHandler = instance ?: synchronized(this) {
            instance ?: run {
                val selector = CampusNetworkSelector(AndroidCampusNetworkProvider(context.applicationContext))
                val handler = Handler(Looper.getMainLooper())
                CampusDirectTransportChannelHandler(selector, CampusDirectHttpClient(selector), { action ->
                    handler.post { action() }
                }).also { instance = it }
            }
        }
    }
}

internal class SingleReplyResult(
    private val delegate: MethodChannel.Result,
    private val postToMain: (() -> Unit) -> Unit,
    private val detached: AtomicBoolean,
) : MethodChannel.Result {
    private val replied = AtomicBoolean(false)

    override fun success(result: Any?) = reply { it.success(result) }

    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
        reply { it.error(errorCode, errorMessage, errorDetails) }

    override fun notImplemented() = reply { it.notImplemented() }

    fun reply(deliver: (MethodChannel.Result) -> Unit) {
        if (!replied.compareAndSet(false, true) || detached.get()) return
        postToMain {
            if (!detached.get()) runCatching { deliver(delegate) }
        }
    }
}
