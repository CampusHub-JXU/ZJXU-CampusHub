package edu.zjxu.jxucampushub.platform.network

import android.net.Network
import android.system.ErrnoException
import android.system.OsConstants
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Dispatcher
import okhttp3.Response
import okhttp3.ConnectionPool
import okhttp3.CookieJar
import okhttp3.Dns
import okhttp3.EventListener
import okhttp3.Headers
import okio.BufferedSink
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.Proxy
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.URI
import java.net.UnknownHostException
import java.net.UnknownServiceException
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import javax.net.SocketFactory
import javax.net.ssl.SSLException

/**
 * 结构化传输异常：向 Dart 层返回机器可判别的错误码与脱敏诊断上下文，
 * 不含口令、Cookie、学号或 query 凭据。
 */
class CampusDirectTransportException(
    val code: String,
    override val message: String,
    val generation: Long,
    val transportType: String,
    val vpnActive: Boolean,
    val fakeIpDetected: Boolean = false,
    cause: Throwable? = null,
    val requestHeadersStarted: Boolean? = null,
    val attemptedGeneration: Long? = null,
) : IOException(message, cause) {
    fun toDetailsMap(): Map<String, Any?> = mapOf(
        "code" to code,
        "generation" to generation,
        "transportType" to transportType,
        "vpnActive" to vpnActive,
        "fakeIpDetected" to fakeIpDetected,
        "requestHeadersStarted" to requestHeadersStarted,
        "attemptedGeneration" to attemptedGeneration,
    )
}

/**
 * 校园直连请求参数。
 */
data class CampusDirectRequest(
    val requestId: String,
    val method: String,
    val url: String,
    val headers: Map<String, List<String>>,
    val body: ByteArray?,
    val connectTimeoutMs: Int,
    val receiveTimeoutMs: Int,
    val expectedGeneration: Long? = null,
    val traceId: String? = null,
)

/**
 * 校园直连响应载体（完整保留多值响应头与原始字节）。
 */
data class CampusDirectResponse(
    val statusCode: Int,
    val headers: Map<String, List<String>>,
    val body: ByteArray,
    val networkGeneration: Long,
    val transportType: String,
    val fakeIpDetected: Boolean,
    val nativeNetMs: Long,
    val traceId: String?,
) {
    fun toChannelMap(): Map<String, Any?> = mapOf(
        "statusCode" to statusCode,
        "headers" to headers,
        "body" to body,
        "networkGeneration" to networkGeneration,
        "transportType" to transportType,
        "fakeIpDetected" to fakeIpDetected,
        "t_native_net_ms" to nativeNetMs,
        "traceId" to traceId,
    )
}

/**
 * 单个可绑定的底层网络传输原语，便于在 JVM 单元测试中使用 MockWebServer 测试
 * SocketFactory / DNS / 连接池回收与 Fake-IP 识别。
 */
interface BoundNetworkTransport {
    val socketFactory: SocketFactory
    fun lookup(hostname: String): List<InetAddress>
}

private class AndroidBoundNetworkTransport(
    private val network: Network,
) : BoundNetworkTransport {
    override val socketFactory: SocketFactory
        get() = network.socketFactory

    override fun lookup(hostname: String): List<InetAddress> =
        network.getAllByName(hostname).toList()
}

private data class DnsAuditResult(
    val addresses: List<InetAddress>,
    val familySummary: String,
    val fakeIpDetected: Boolean,
)

/**
 * 绑定至选定物理网络的 OkHttp 直连 HTTP 客户端。
 *
 * 核心不变量：
 * 1. 按 `(networkHandle, networkGeneration)` 独立绑定 `network.getAllByName` 与
 *    `network.socketFactory`，且强制 `Proxy.NO_PROXY`；
 * 2. 网络代次变化时立即淘汰并关闭旧连接池；
 * 3. `followRedirects(false)` + `CookieJar.NO_COOKIES`，重定向上层路径校验与 Cookie
 *    隔离仍完全由 Dart 侧控制；
 * 4. 保持标准系统 TLS / SNI / 证书校验，不绕过任何系统安全策略。
 */
class CampusDirectHttpClient(
    private val selector: CampusNetworkSelector,
    private val allowLoopbackForTests: Boolean = false,
    private val testBoundTransportProvider: ((Long) -> BoundNetworkTransport?)? = null,
    private val systemDefaultClientProvider: (() -> OkHttpClient)? = null,
    private val maxOutstanding: Int = 80,
) {
    private data class ClientSlot(
        val networkHandle: Long,
        val generation: Long,
        val client: OkHttpClient,
    )

    class Session internal constructor() {
        @Volatile internal var closed = false
        internal val earlyCancels = mutableMapOf<String, Long>()
        internal var rejectUntilNanos: Long? = null
    }

    private data class CallKey(val session: Session, val requestId: String)

    private class TaggedCall(val generation: Long) {
        var call: Call? = null
        var cancelled = false
    }

    private class DiagnosticRun(
        val session: Session,
        val snapshot: CampusNetworkSnapshot,
        val complete: (Result<Map<String, Any?>>) -> Unit,
    ) {
        var call: Call? = null
        lateinit var worker: Runnable
    }

    private val stateLock = Any()
    private val diagnostics = mutableSetOf<DiagnosticRun>()
    private val inFlightCalls = mutableMapOf<CallKey, TaggedCall>()
    private val dispatcher = Dispatcher().apply {
        maxRequests = 64
        maxRequestsPerHost = 10
    }
    private val preparationExecutor = ThreadPoolExecutor(
        2, 2, 10L, TimeUnit.SECONDS, ArrayBlockingQueue(maxOutstanding),
    ).apply { allowCoreThreadTimeOut(true) }
    private val diagnosticsExecutor = ThreadPoolExecutor(
        1, 1, 10L, TimeUnit.SECONDS, ArrayBlockingQueue(1),
    ).apply { allowCoreThreadTimeOut(true) }
    private var cachedSlot: ClientSlot? = null

    init {
        selector.addGenerationListener { snapshot -> retireOlderThan(snapshot.generation) }
    }

    fun enqueueSend(
        session: Session,
        request: CampusDirectRequest,
        complete: (Result<CampusDirectResponse>) -> Unit,
    ) {
        val snapshot = selector.currentSnapshot()
        val key = CallKey(session, request.requestId)
        val tagged = TaggedCall(snapshot.generation)
        val admissionFailure = synchronized(stateLock) {
            val now = System.nanoTime()
            session.earlyCancels.values.removeAll { now - it >= 0 }
            val cancelledEarly = session.earlyCancels.remove(request.requestId) != null
            val rejectUntil = session.rejectUntilNanos
            when {
                session.closed || cancelledEarly -> cancelled(snapshot)
                request.expectedGeneration != null && request.expectedGeneration != 0L &&
                    request.expectedGeneration != snapshot.generation ->
                    generationChanged(selector.currentSnapshot(), request.expectedGeneration, requestHeadersStarted = false)
                key in inFlightCalls -> IllegalArgumentException("Duplicate requestId")
                (rejectUntil != null && now - rejectUntil < 0) || inFlightCalls.size >= maxOutstanding ->
                    failure(ERROR_BUSY, "校园直连队列已满", snapshot, requestHeadersStarted = false)
                else -> {
                    inFlightCalls[key] = tagged
                    null
                }
            }
        }
        if (admissionFailure != null) {
            complete(Result.failure(admissionFailure))
            return
        }

        var headersStarted = false
        var fakeIpDetected = false
        fun finish(response: Result<CampusDirectResponse>) {
            val terminal = synchronized(stateLock) {
                if (inFlightCalls[key] !== tagged) return
                inFlightCalls.remove(key)
                when {
                    tagged.cancelled || session.closed -> Result.failure(cancelled(snapshot, headersStarted))
                    selector.currentGeneration != tagged.generation ->
                        Result.failure(generationChanged(selector.currentSnapshot(), tagged.generation, headersStarted))
                    else -> response
                }
            }
            complete(terminal)
        }

        preparationExecutor.execute {
            if (synchronized(stateLock) { session.closed || tagged.cancelled || selector.currentGeneration != tagged.generation }) {
                finish(Result.failure(cancelled(snapshot)))
                return@execute
            }
            try {
                val uri = parseAndValidateCampusUri(request.url)
                val handle = snapshot.selectedHandle ?: throw failure(
                    ERROR_NETWORK_UNAVAILABLE, "未检测到可用的物理直连网络", snapshot,
                )
                enforceCleartextPolicy(uri, snapshot)
                val transport = resolveBoundTransport(snapshot) ?: throw failure(
                    ERROR_NETWORK_UNAVAILABLE, "物理网络对象已失效，等待新网络就绪", snapshot,
                )
                val baseClient = getOrCreateClient(handle, snapshot.generation, transport)
                val wireRequest = buildOkHttpRequest(uri.toString(), request)
                val canRetry = wireRequest.method in SAFE_RETRY_METHODS
                val call = baseClient.newBuilder()
                    .retryOnConnectionFailure(canRetry)
                    .addNetworkInterceptor { chain ->
                        // Status follow-ups can bypass retryOnConnectionFailure, including bodyless requests.
                        if (!canRetry && headersStarted) throw ReplayBlockedException()
                        chain.proceed(chain.request())
                    }
                    .dns(object : Dns {
                        override fun lookup(hostname: String): List<InetAddress> {
                            val audit = performLookup(transport, hostname)
                            if (audit.fakeIpDetected) {
                                fakeIpDetected = true
                                throw FakeIpDetectedException(hostname)
                            }
                            return audit.addresses
                        }
                    })
                    .addInterceptor { chain ->
                        // OkHttp's async worker rethrows unchecked exceptions after notifying its callback.
                        try {
                            chain.proceed(chain.request())
                        } catch (error: RuntimeException) {
                            throw IOException("Native network failed", error)
                        }
                    }
                    .eventListener(object : EventListener() {
                        override fun requestHeadersStart(call: Call) {
                            headersStarted = true
                        }
                    })
                    .connectTimeout(request.connectTimeoutMs.coerceAtLeast(1000).toLong(), TimeUnit.MILLISECONDS)
                    .readTimeout(request.receiveTimeoutMs.coerceAtLeast(1000).toLong(), TimeUnit.MILLISECONDS)
                    .writeTimeout(request.receiveTimeoutMs.coerceAtLeast(1000).toLong(), TimeUnit.MILLISECONDS)
                    .build().newCall(wireRequest)
                val enqueueNanos = System.nanoTime()
                val callback = object : Callback {
                    override fun onFailure(call: Call, e: IOException) {
                        finish(Result.failure(classifyFailure(
                            error = e,
                            snapshot = snapshot,
                            requestGeneration = snapshot.generation,
                            fakeIpDetected = fakeIpDetected,
                            wasCancelled = call.isCanceled(),
                            requestHeadersStarted = headersStarted,
                        )))
                    }

                    override fun onResponse(call: Call, response: Response) {
                        val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - enqueueNanos)
                        val mapped = try {
                            response.use {
                                if (call.isCanceled()) throw IOException("Request cancelled")
                                CampusDirectResponse(
                                    statusCode = it.code,
                                    headers = it.headers.toMultimap(),
                                    body = it.body?.bytes() ?: ByteArray(0),
                                    networkGeneration = snapshot.generation,
                                    transportType = snapshot.transportType,
                                    fakeIpDetected = false,
                                    nativeNetMs = elapsedMs,
                                    traceId = request.traceId,
                                )
                            }
                        } catch (error: IOException) {
                            onFailure(call, error)
                            return
                        } catch (error: RuntimeException) {
                            onFailure(call, IOException("Native response failed", error))
                            return
                        }
                        finish(Result.success(mapped))
                    }
                }
                val submitted = synchronized(stateLock) {
                    if (tagged.cancelled || session.closed || selector.currentGeneration != tagged.generation) {
                        false
                    } else {
                        tagged.call = call
                        call.enqueue(callback)
                        true
                    }
                }
                if (!submitted) finish(Result.failure(cancelled(snapshot)))
            } catch (error: SecurityException) {
                selector.markVpnBypassBlocked(snapshot.generation)
                finish(Result.failure(failure(ERROR_VPN_POLICY_BLOCKED, "当前系统 VPN 策略禁止应用直连绕行", snapshot)))
            } catch (error: Exception) {
                finish(Result.failure(error))
            }
        }
    }

    fun cancel(session: Session, requestId: String): Boolean = synchronized(stateLock) {
        if (session.closed) return@synchronized false
        val tagged = inFlightCalls[CallKey(session, requestId)]
        if (tagged == null) {
            // shortcut: Match early cancellation for the 30s channel admission window, extend with a registration handshake if callers defer send.
            val now = System.nanoTime()
            session.earlyCancels.values.removeAll { now - it >= 0 }
            val expires = now + EARLY_CANCEL_NANOS
            if (requestId in session.earlyCancels || session.earlyCancels.size < MAX_EARLY_CANCELS) {
                session.earlyCancels[requestId] = expires
            } else {
                session.rejectUntilNanos = expires
            }
            return@synchronized false
        }
        tagged.cancelled = true
        tagged.call?.cancel()
        true
    }

    fun cancelForSession(session: Session) = synchronized(stateLock) {
        session.closed = true
        session.earlyCancels.clear()
        diagnostics.filter { it.session === session }.forEach(::removeDiagnostic)
        inFlightCalls.forEach { (key, tagged) ->
            if (key.session === session) tagged.call?.cancel()
        }
    }

    fun retireOlderThan(generation: Long) {
        // A Dart caller can only retire generations the native selector has already left.
        if (generation > selector.currentGeneration) return
        val (retired, obsoleteDiagnostics) = synchronized(stateLock) {
            inFlightCalls.values.forEach { tagged ->
                if (tagged.generation < generation) tagged.call?.cancel()
            }
            val obsolete = diagnostics.filter { it.snapshot.generation < generation }
            obsolete.forEach(::removeDiagnostic)
            cachedSlot?.takeIf { it.generation < generation }?.also { cachedSlot = null } to obsolete
        }
        retired?.client?.connectionPool?.evictAll()
        obsoleteDiagnostics.forEach { it.complete(Result.failure(staleDiagnostic(it))) }
    }

    fun runDiagnosticsAsync(
        session: Session,
        probeUrls: List<String> = DEFAULT_DIAGNOSTIC_TARGETS,
        complete: (Result<Map<String, Any?>>) -> Unit,
    ) {
        val run = DiagnosticRun(session, selector.currentSnapshot(), complete)
        run.worker = Runnable {
            val result = runCatching { runDiagnostics(run, probeUrls) }
            val deliver = synchronized(stateLock) { diagnostics.remove(run) }
            if (deliver) {
                complete(if (selector.currentGeneration == run.snapshot.generation) result else Result.failure(staleDiagnostic(run)))
            }
        }
        val rejected = synchronized(stateLock) {
            if (session.closed) return
            if (run.snapshot.generation != selector.currentGeneration) {
                staleDiagnostic(run)
            } else {
                diagnostics.add(run)
                try {
                    diagnosticsExecutor.execute(run.worker)
                    null
                } catch (_: RejectedExecutionException) {
                    diagnostics.remove(run)
                    failure(ERROR_BUSY, "校园诊断队列已满", run.snapshot)
                }
            }
        }
        if (rejected != null) complete(Result.failure(rejected))
    }

    // Called under stateLock so retirement and Call registration are mutually exclusive.
    private fun removeDiagnostic(run: DiagnosticRun) {
        diagnostics.remove(run)
        diagnosticsExecutor.remove(run.worker)
        run.call?.cancel()
    }

    private fun staleDiagnostic(run: DiagnosticRun): CampusDirectTransportException {
        val current = selector.currentSnapshot()
        return CampusDirectTransportException(
            ERROR_GENERATION_CHANGED, "诊断期间网络代际已变化",
            current.generation, current.transportType, current.vpnActive,
            attemptedGeneration = run.snapshot.generation,
        )
    }

    private fun checkDiagnostic(run: DiagnosticRun) {
        if (run.session.closed) throw cancelled(run.snapshot)
        if (run.snapshot.generation != selector.currentGeneration) throw staleDiagnostic(run)
    }

    private fun failure(
        code: String,
        message: String,
        snapshot: CampusNetworkSnapshot,
        requestHeadersStarted: Boolean? = null,
    ) = CampusDirectTransportException(
        code, message, snapshot.generation, snapshot.transportType, snapshot.vpnActive,
        requestHeadersStarted = requestHeadersStarted,
    )

    private fun cancelled(snapshot: CampusNetworkSnapshot, requestHeadersStarted: Boolean = false) =
        failure(ERROR_CANCELLED, "请求已取消", snapshot, requestHeadersStarted)

    private fun generationChanged(snapshot: CampusNetworkSnapshot, attempted: Long, requestHeadersStarted: Boolean) =
        CampusDirectTransportException(
            ERROR_GENERATION_CHANGED, "底层网络代际已变化", snapshot.generation, snapshot.transportType, snapshot.vpnActive,
            requestHeadersStarted = requestHeadersStarted, attemptedGeneration = attempted,
        )

    /**
     * 四组排查与脱敏对比探测：在同一次快照中对比「物理直连绑定」与「系统默认路由」
     * 对 `newca.zjxu.edu.cn` 与 `jwzx.zjxu.edu.cn` 的真实可达性与跳向（仅保留
     * host+path，不泄露 query/ST/verify/Cookie）。
     */
    private fun runDiagnostics(
        run: DiagnosticRun,
        probeUrls: List<String>,
    ): Map<String, Any?> {
        val snapshot = run.snapshot
        val probes = mutableListOf<Map<String, Any?>>()

        for (rawUrl in probeUrls) {
            checkDiagnostic(run)
            val targetUri = parseAndValidateCampusUri(rawUrl)
            probes.add(
                runSingleDiagnosticProbe(
                    run = run,
                    targetUri = targetUri,
                    routeMode = "native_direct_bound",
                ),
            )
            probes.add(
                runSingleDiagnosticProbe(
                    run = run,
                    targetUri = targetUri,
                    routeMode = "system_default_route",
                ),
            )
        }

        checkDiagnostic(run)
        return mapOf(
            "snapshot" to snapshot.toChannelMap(),
            "probes" to probes,
        )
    }

    private fun runSingleDiagnosticProbe(
        run: DiagnosticRun,
        targetUri: URI,
        routeMode: String,
    ): Map<String, Any?> {
        checkDiagnostic(run)
        val snapshot = run.snapshot
        val stopwatchStart = System.nanoTime()
        var dnsSummary = "none"
        var fakeIp = false
        var statusCode: Int? = null
        var redirectTarget: String? = null
        var errorCode: String? = null
        val chain = mutableListOf<Map<String, Any?>>()

        try {
            val client = if (routeMode == "native_direct_bound") {
                val handle = snapshot.selectedHandle
                val transport = if (handle != null) resolveBoundTransport(snapshot) else null
                if (handle == null || transport == null) {
                    throw CampusDirectTransportException(
                        code = ERROR_NETWORK_UNAVAILABLE,
                        message = "无物理网络",
                        generation = snapshot.generation,
                        transportType = snapshot.transportType,
                        vpnActive = snapshot.vpnActive,
                    )
                }
                newBoundClient(transport)
                    .dns(
                        object : Dns {
                            override fun lookup(hostname: String): List<InetAddress> {
                                val audit = performLookup(transport, hostname)
                                if (dnsSummary == "none") {
                                    dnsSummary = audit.familySummary
                                }
                                if (audit.fakeIpDetected) {
                                    fakeIp = true
                                    throw FakeIpDetectedException(hostname)
                                }
                                return audit.addresses
                            }
                        },
                    )
                    .connectTimeout(6, TimeUnit.SECONDS)
                    .readTimeout(6, TimeUnit.SECONDS)
                    .build()
            } else {
                val audit = performLookupAddresses(InetAddress.getAllByName(targetUri.host).toList())
                dnsSummary = audit.familySummary
                fakeIp = audit.fakeIpDetected
                (systemDefaultClientProvider?.invoke() ?: OkHttpClient.Builder()
                    .followRedirects(false)
                    .followSslRedirects(false)
                    .cookieJar(CookieJar.NO_COOKIES)
                    .connectTimeout(6, TimeUnit.SECONDS)
                    .readTimeout(6, TimeUnit.SECONDS)
                    .build())
            }

            var current = targetUri
            for (hop in 0 until MAX_DIAGNOSTIC_HOPS) {
                if (routeMode == "native_direct_bound") {
                    try {
                        enforceCleartextPolicy(current, snapshot)
                    } catch (policy: CampusDirectTransportException) {
                        errorCode = policy.code
                        chain.add(diagnosticHopEntry(current, null, policy.code))
                        break
                    }
                }
                var rawLocation: String? = null
                try {
                    val req = Request.Builder().url(current.toString()).get().build()
                    val call = client.newCall(req)
                    synchronized(stateLock) {
                        checkDiagnostic(run)
                        run.call = call
                    }
                    try {
                        call.execute().use { resp ->
                            statusCode = resp.code
                            rawLocation = resp.header("location")
                            if (hop == 0 && !rawLocation.isNullOrBlank()) {
                                redirectTarget = sanitizeLocationForDiagnostics(current, rawLocation)
                            }
                        }
                    } finally {
                        synchronized(stateLock) { run.call = null }
                    }
                } catch (t: Throwable) {
                    val classified = classifyDiagnosticThrowable(t, snapshot, fakeIp)
                    errorCode = classified.code
                    fakeIp = fakeIp || classified.fakeIpDetected
                    chain.add(diagnosticHopEntry(current, null, classified.code))
                    break
                }

                chain.add(diagnosticHopEntry(current, statusCode, null))
                val location = rawLocation
                val status = statusCode ?: 0
                if (location.isNullOrBlank() || status !in 301..308) break

                val next = runCatching { current.resolve(location.trim()) }.getOrNull()
                if (next == null || (next.scheme != "http" && next.scheme != "https")) {
                    errorCode = ERROR_POLICY_BLOCKED_REDIRECT
                    chain.add(
                        mapOf(
                            "target" to sanitizeLocationForDiagnostics(current, location),
                            "statusCode" to null,
                            "errorCode" to ERROR_POLICY_BLOCKED_REDIRECT,
                        ),
                    )
                    break
                }
                current = next
            }
        } catch (t: Throwable) {
            val classified = classifyDiagnosticThrowable(t, snapshot, fakeIp)
            errorCode = classified.code
            fakeIp = fakeIp || classified.fakeIpDetected
        }

        val latencyMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - stopwatchStart)
        return mapOf(
            "target" to "${targetUri.scheme}://${targetUri.host}${targetUri.path.ifEmpty { "/" }}",
            "routeMode" to routeMode,
            "networkGeneration" to snapshot.generation,
            "transportType" to snapshot.transportType,
            "dnsSummary" to dnsSummary,
            "fakeIpDetected" to fakeIp,
            "statusCode" to statusCode,
            "redirectTarget" to redirectTarget,
            "errorCode" to errorCode,
            "latencyMs" to latencyMs,
            "chain" to chain,
        )
    }

    private fun diagnosticHopEntry(
        uri: URI,
        statusCode: Int?,
        errorCode: String?,
    ): Map<String, Any?> = mapOf(
        "target" to "${uri.scheme}://${uri.host}${(uri.rawPath ?: "/").substringBefore(';')}",
        "statusCode" to statusCode,
        "errorCode" to errorCode,
    )

    private fun classifyDiagnosticThrowable(
        throwable: Throwable,
        snapshot: CampusNetworkSnapshot,
        fakeIp: Boolean,
    ): CampusDirectTransportException = when (throwable) {
        is CampusDirectTransportException -> throwable
        is IOException -> classifyFailure(
            error = throwable,
            snapshot = snapshot,
            requestGeneration = snapshot.generation,
            fakeIpDetected = fakeIp || throwable is FakeIpDetectedException,
            wasCancelled = false,
        )
        is SecurityException -> CampusDirectTransportException(
            code = ERROR_VPN_POLICY_BLOCKED,
            message = "VPN 策略限制直连",
            generation = snapshot.generation,
            transportType = snapshot.transportType,
            vpnActive = snapshot.vpnActive,
        )
        else -> CampusDirectTransportException(
            code = ERROR_CONNECT_FAILED,
            message = throwable.javaClass.simpleName,
            generation = snapshot.generation,
            transportType = snapshot.transportType,
            vpnActive = snapshot.vpnActive,
        )
    }

    private fun resolveBoundTransport(snapshot: CampusNetworkSnapshot): BoundNetworkTransport? {
        val handle = snapshot.selectedHandle ?: return null
        testBoundTransportProvider?.invoke(handle)?.let { return it }
        val network = selector.resolveNetwork(handle) ?: return null
        return AndroidBoundNetworkTransport(network)
    }

    private fun getOrCreateClient(
        networkHandle: Long,
        generation: Long,
        transport: BoundNetworkTransport,
    ): OkHttpClient {
        synchronized(stateLock) {
            cachedSlot?.let { if (it.networkHandle == networkHandle && it.generation == generation) return it.client }
        }
        val created = newBoundClient(transport).dispatcher(dispatcher).build()
        val previous = synchronized(stateLock) {
            if (selector.currentGeneration != generation) {
                throw generationChanged(selector.currentSnapshot(), generation, requestHeadersStarted = false)
            }
            val existing = cachedSlot
            if (existing != null && existing.networkHandle == networkHandle && existing.generation == generation) {
                return existing.client
            }
            cachedSlot = ClientSlot(networkHandle, generation, created)
            existing
        }
        previous?.client?.connectionPool?.evictAll()
        return created
    }

    private fun newBoundClient(transport: BoundNetworkTransport) = OkHttpClient.Builder()
        .proxy(Proxy.NO_PROXY)
        .socketFactory(transport.socketFactory)
        .followRedirects(false)
        .followSslRedirects(false)
        .cookieJar(CookieJar.NO_COOKIES)
        .connectionPool(ConnectionPool(5, 30, TimeUnit.SECONDS))

    private fun buildOkHttpRequest(url: String, request: CampusDirectRequest): Request {
        val builder = Request.Builder().url(url)
        var contentType: String? = null
        for ((name, values) in request.headers) {
            if (name.equals("content-length", ignoreCase = true) ||
                name.equals("host", ignoreCase = true)
            ) {
                continue
            }
            if (name.equals("content-type", ignoreCase = true)) {
                contentType = values.firstOrNull()
            }
            for (value in values) {
                builder.addHeader(name, value)
            }
        }

        val upperMethod = request.method.uppercase()
        val bodyBytes = request.body
        val requestBody: RequestBody? = when {
            upperMethod == "GET" || upperMethod == "HEAD" -> null
            bodyBytes != null -> bodyBytes.toRequestBody(contentType?.toMediaTypeOrNull())
            upperMethod == "POST" || upperMethod == "PUT" || upperMethod == "PATCH" ->
                ByteArray(0).toRequestBody(contentType?.toMediaTypeOrNull())
            else -> null
        }
        val body = if (requestBody != null && upperMethod !in SAFE_RETRY_METHODS) {
            object : RequestBody() {
                override fun contentType() = requestBody.contentType()
                override fun contentLength() = requestBody.contentLength()
                override fun writeTo(sink: BufferedSink) = requestBody.writeTo(sink)
                override fun isOneShot() = true
            }
        } else requestBody
        builder.method(upperMethod, body)
        return builder.build()
    }

    private fun performLookup(transport: BoundNetworkTransport, hostname: String): DnsAuditResult {
        val addresses = transport.lookup(hostname)
        if (addresses.isEmpty()) {
            throw UnknownHostException("Empty DNS result for $hostname")
        }
        return performLookupAddresses(addresses)
    }

    private fun performLookupAddresses(addresses: List<InetAddress>): DnsAuditResult {
        var hasV4 = false
        var hasV6 = false
        var fakeIp = false
        for (addr in addresses) {
            if (addr is Inet4Address) hasV4 = true
            if (addr is Inet6Address) hasV6 = true
            if (isFakeIpAddress(addr)) fakeIp = true
        }
        val family = when {
            hasV4 && hasV6 -> "dual"
            hasV4 -> "ipv4"
            hasV6 -> "ipv6"
            else -> "none"
        }
        return DnsAuditResult(
            addresses = addresses,
            familySummary = family,
            fakeIpDetected = fakeIp,
        )
    }

    internal fun classifyFailure(
        error: IOException,
        snapshot: CampusNetworkSnapshot,
        requestGeneration: Long,
        fakeIpDetected: Boolean,
        wasCancelled: Boolean,
        requestHeadersStarted: Boolean = false,
    ): CampusDirectTransportException {
        if (wasCancelled) {
            return CampusDirectTransportException(
                code = ERROR_CANCELLED,
                message = "请求已取消",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                fakeIpDetected = fakeIpDetected && !requestHeadersStarted,
                cause = error,
            )
        }
        if (!requestHeadersStarted && (fakeIpDetected || error is FakeIpDetectedException)) {
            return CampusDirectTransportException(
                code = ERROR_FAKE_IP_DETECTED,
                message = "检测到 Fake-IP DNS 污染（198.18.0.0/15 或 fc00::/7），直连物理接口无法访问虚拟代理地址",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                fakeIpDetected = true,
                cause = error,
                requestHeadersStarted = false,
            )
        }
        if (selector.currentGeneration != requestGeneration) {
            return CampusDirectTransportException(
                code = ERROR_GENERATION_CHANGED,
                message = "底层网络已切换，旧连接请求中止",
                generation = selector.currentGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        if (error is ReplayBlockedException) {
            return failure(ERROR_REPLAY_BLOCKED, "请求已发送，已阻止传输层自动重发", snapshot, requestHeadersStarted = true)
        }
        if (looksLikeCleartextBlock(error)) {
            return CampusDirectTransportException(
                code = ERROR_CLEARTEXT_BLOCKED,
                message = "Android 网络安全策略禁止明文 HTTP 请求",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        if (error.cause is SecurityException || isVpnPolicyBlockedFailure(error, snapshot.vpnActive)) {
            selector.markVpnBypassBlocked(requestGeneration)
            return CampusDirectTransportException(
                code = ERROR_VPN_POLICY_BLOCKED,
                message = "系统 VPN 策略（始终开启/锁定或禁止绕行）阻断了物理直连",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        if (error is UnknownHostException) {
            return CampusDirectTransportException(
                code = ERROR_DNS_FAILED,
                message = "物理网络 DNS 解析失败",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        if (error is SSLException) {
            return CampusDirectTransportException(
                code = ERROR_TLS_FAILED,
                message = "校园站点 TLS 握手或证书校验失败",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        if (error is SocketTimeoutException ||
            (error is InterruptedIOException && error.message?.contains("timeout", ignoreCase = true) == true)
        ) {
            return CampusDirectTransportException(
                code = ERROR_TIMEOUT,
                message = "直连请求超时",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        if (!snapshot.hasPhysicalNetwork) {
            return CampusDirectTransportException(
                code = ERROR_NETWORK_UNAVAILABLE,
                message = "物理网络不可用",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        if (error is ConnectException || error is SocketException) {
            return CampusDirectTransportException(
                code = ERROR_CONNECT_FAILED,
                message = "直连物理 socket 建连失败",
                generation = requestGeneration,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = error,
            )
        }
        return CampusDirectTransportException(
            code = ERROR_CONNECT_FAILED,
            message = "直连网络传输异常",
            generation = requestGeneration,
            transportType = snapshot.transportType,
            vpnActive = snapshot.vpnActive,
            cause = error,
        )
    }

    private fun parseAndValidateCampusUri(rawUrl: String): URI {
        val uri = runCatching { URI(rawUrl.trim()) }.getOrNull()
            ?: throw IllegalArgumentException("Invalid URI")
        val scheme = uri.scheme?.lowercase() ?: ""
        val host = uri.host?.lowercase() ?: ""
        if (scheme != "http" && scheme != "https") {
            throw IllegalArgumentException("Unsupported scheme: $scheme")
        }
        val isCampus = host == "zjxu.edu.cn" || host.endsWith(".zjxu.edu.cn")
        val isLoopback = allowLoopbackForTests && (host == "127.0.0.1" || host == "localhost")
        if (!isCampus && !isLoopback) {
            throw IllegalArgumentException("Android direct transport only handles campus hosts, got: $host")
        }
        return uri
    }

    private class ReplayBlockedException : IOException()

    private class FakeIpDetectedException(host: String) :
        IOException("Fake-IP address resolved for $host")

    /** OkHttp / Android 网络安全策略给出的明文阻断通常表现为 UnknownServiceException。 */
    private fun looksLikeCleartextBlock(error: Throwable): Boolean {
        var cur: Throwable? = error
        while (cur != null) {
            if (cur is UnknownServiceException) return true
            val msg = cur.message?.lowercase() ?: ""
            if (msg.contains("cleartext") ||
                msg.contains("plaintext") ||
                msg.contains("network security policy")
            ) {
                return true
            }
            cur = cur.cause
        }
        return false
    }

    /**
     * 明文 HTTP 白名单：与 `res/xml/network_security_config.xml` 保持一致，
     * 且 jwc 仅允许 CAS 回调所在路径前缀，禁止整站明文。
     */
    private fun enforceCleartextPolicy(uri: URI, snapshot: CampusNetworkSnapshot) {
        if (!uri.scheme.equals("http", ignoreCase = true)) return
        val host = uri.host?.lowercase() ?: ""
        if (allowLoopbackForTests && (host == "127.0.0.1" || host == "localhost")) {
            return
        }
        val path = (uri.rawPath ?: "/").lowercase()
        if (!isCleartextRequestAllowed(host, path)) {
            throw CampusDirectTransportException(
                code = ERROR_CLEARTEXT_BLOCKED,
                message = "校园直连仅允许特定站点的明文回调，已拒绝 ${uri.scheme}://$host$path",
                generation = snapshot.generation,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
            )
        }
    }

    companion object {
        private val SAFE_RETRY_METHODS = setOf("GET", "HEAD", "OPTIONS")
        const val ERROR_VPN_POLICY_BLOCKED = "vpn_policy_blocked"
        const val ERROR_FAKE_IP_DETECTED = "fake_ip_detected"
        const val ERROR_DNS_FAILED = "dns_failed"
        const val ERROR_NETWORK_UNAVAILABLE = "network_unavailable"
        const val ERROR_CONNECT_FAILED = "connect_failed"
        const val ERROR_TLS_FAILED = "tls_failed"
        const val ERROR_TIMEOUT = "timeout"
        const val ERROR_GENERATION_CHANGED = "generation_changed"
        const val ERROR_BUSY = "transport_busy"
        private const val MAX_EARLY_CANCELS = 80
        private val EARLY_CANCEL_NANOS = TimeUnit.SECONDS.toNanos(30)
        const val ERROR_CANCELLED = "cancelled"
        const val ERROR_CLEARTEXT_BLOCKED = "cleartext_blocked"
        const val ERROR_REPLAY_BLOCKED = "replay_blocked"
        const val ERROR_POLICY_BLOCKED_REDIRECT = "blocked_redirect"
        const val MAX_DIAGNOSTIC_HOPS = 4

        /** 教务处 CAS 回调（`clogin.jsp`）所在路径前缀，仅此前缀允许明文。 */
        internal const val CLEARTEXT_JWC_AUTH_PATH_PREFIX =
            "/system/resource/code/auth/"

        /** 畅行嘉大 8443 CAS 回调路径前缀，仅此前缀允许明文。 */
        internal const val CLEARTEXT_ZHX_AUTH_PATH_PREFIX = "/api/wap/cas_login_back"

        /** 与 network_security_config.xml 对齐的明文站点（整站允许）。 */
        internal val CLEARTEXT_HOSTS = setOf(
            "jdhq.wap.zjxu.edu.cn",
            "ecard.zjxu.edu.cn",
            "job.zjxu.edu.cn",
            "jdxljk.zjxu.edu.cn",
            "lxxt.zjxu.edu.cn",
            "sjjx.zjxu.edu.cn",
            "jkjy.zjxu.edu.cn",
        )

        internal fun isCleartextRequestAllowed(host: String, path: String): Boolean {
            val normalizedHost = host.lowercase()
            val normalizedPath = path.lowercase()
            return when (normalizedHost) {
                "jwc.zjxu.edu.cn" ->
                    normalizedPath.startsWith(CLEARTEXT_JWC_AUTH_PATH_PREFIX)
                "zhx.zjxu.edu.cn" ->
                    normalizedPath.startsWith(CLEARTEXT_ZHX_AUTH_PATH_PREFIX)
                in CLEARTEXT_HOSTS -> true
                else -> false
            }
        }

        val DEFAULT_DIAGNOSTIC_TARGETS = listOf(
            "https://newca.zjxu.edu.cn/cas/login",
            "https://jwzx.zjxu.edu.cn/jwglxt/",
            "https://jwc.zjxu.edu.cn/list.jsp?urltype=tree.TreeTempUrl&wbtreeid=1046",
            "http://jwc.zjxu.edu.cn/system/resource/code/auth/clogin.jsp",
            "https://mobilehall.zjxu.edu.cn/",
        )

        /**
         * 检测 RFC 2544 Clash/mihomo IPv4 Fake-IP 段 (`198.18.0.0/15`) 或
         * IPv6 Fake-IP/ULA 段 (`fc00::/7`)。
         */
        fun isFakeIpAddress(address: InetAddress): Boolean {
            val bytes = address.address
            return when (address) {
                is Inet4Address -> {
                    if (bytes.size != 4) return false
                    val b0 = bytes[0].toInt() and 0xff
                    val b1 = bytes[1].toInt() and 0xff
                    b0 == 198 && (b1 == 18 || b1 == 19)
                }
                is Inet6Address -> {
                    if (bytes.size != 16) return false
                    (bytes[0].toInt() and 0xfe) == 0xfc
                }
                else -> false
            }
        }

        internal fun sanitizeLocationForDiagnostics(base: URI, rawLocation: String): String {
            return runCatching {
                val resolved = base.resolve(rawLocation.trim())
                val host = resolved.host ?: return@runCatching "[relative]"
                val path = (resolved.rawPath ?: "/").substringBefore(';')
                "${resolved.scheme ?: "https"}://$host$path"
            }.getOrDefault("[unparseable]")
        }

        internal fun isVpnPolicyBlockedFailure(error: Throwable, vpnActive: Boolean): Boolean {
            var cur: Throwable? = error
            while (cur != null) {
                if (cur is SecurityException) return true
                if (cur is ErrnoException && vpnActive) {
                    if (cur.errno == OsConstants.EPERM ||
                        cur.errno == OsConstants.EACCES ||
                        cur.errno == OsConstants.ENETUNREACH
                    ) {
                        return true
                    }
                }
                val msg = cur.message?.lowercase() ?: ""
                if (vpnActive && (msg.contains("eperm") || msg.contains("operation not permitted"))) {
                    return true
                }
                cur = cur.cause
            }
            return false
        }
    }
}
