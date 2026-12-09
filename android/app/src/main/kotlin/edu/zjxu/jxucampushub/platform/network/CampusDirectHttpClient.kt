package edu.zjxu.jxucampushub.platform.network

import android.net.Network
import android.system.ErrnoException
import android.system.OsConstants
import okhttp3.Call
import okhttp3.ConnectionPool
import okhttp3.CookieJar
import okhttp3.Dns
import okhttp3.EventListener
import okhttp3.Headers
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
import java.util.concurrent.ConcurrentHashMap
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
) : IOException(message, cause) {
    fun toDetailsMap(): Map<String, Any?> = mapOf(
        "code" to code,
        "generation" to generation,
        "transportType" to transportType,
        "vpnActive" to vpnActive,
        "fakeIpDetected" to fakeIpDetected,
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
) {
    fun toChannelMap(): Map<String, Any?> = mapOf(
        "statusCode" to statusCode,
        "headers" to headers,
        "body" to body,
        "networkGeneration" to networkGeneration,
        "transportType" to transportType,
        "fakeIpDetected" to fakeIpDetected,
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
) {
    private data class ClientSlot(
        val networkHandle: Long,
        val generation: Long,
        val client: OkHttpClient,
    )

    private val clientLock = Any()
    private val inFlightCalls = ConcurrentHashMap<String, Call>()
    private var cachedSlot: ClientSlot? = null

    init {
        selector.addGenerationListener { snapshot ->
            evictIfGenerationChanged(snapshot.generation)
        }
    }

    fun send(request: CampusDirectRequest): CampusDirectResponse {
        val uri = parseAndValidateCampusUri(request.url)
        val snapshot = selector.currentSnapshot()
        if (!snapshot.hasPhysicalNetwork || snapshot.selectedHandle == null) {
            throw CampusDirectTransportException(
                code = ERROR_NETWORK_UNAVAILABLE,
                message = "未检测到可用的物理直连网络",
                generation = snapshot.generation,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
            )
        }
        enforceCleartextPolicy(uri, snapshot)

        val boundTransport = resolveBoundTransport(snapshot)
            ?: throw CampusDirectTransportException(
                code = ERROR_NETWORK_UNAVAILABLE,
                message = "物理网络对象已失效，等待新网络就绪",
                generation = snapshot.generation,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
            )

        val generation = snapshot.generation
        val baseClient = getOrCreateClient(
            networkHandle = snapshot.selectedHandle,
            generation = generation,
            transport = boundTransport,
        )

        var fakeIpDetected = false
        var requestHeadersStarted = false
        val auditedDns = object : Dns {
            override fun lookup(hostname: String): List<InetAddress> {
                val audit = performLookup(boundTransport, hostname)
                if (audit.fakeIpDetected) {
                    fakeIpDetected = true
                    throw FakeIpDetectedException(hostname)
                }
                return audit.addresses
            }
        }

        val callClient = baseClient.newBuilder()
            .dns(auditedDns)
            .eventListener(object : EventListener() {
                override fun requestHeadersStart(call: Call) {
                    requestHeadersStarted = true
                }
            })
            .connectTimeout(request.connectTimeoutMs.coerceAtLeast(1000).toLong(), TimeUnit.MILLISECONDS)
            .readTimeout(request.receiveTimeoutMs.coerceAtLeast(1000).toLong(), TimeUnit.MILLISECONDS)
            .writeTimeout(request.receiveTimeoutMs.coerceAtLeast(1000).toLong(), TimeUnit.MILLISECONDS)
            .build()

        val okRequest = buildOkHttpRequest(uri.toString(), request)
        val call = callClient.newCall(okRequest)
        inFlightCalls[request.requestId] = call

        return try {
            call.execute().use { response ->
                val headersMap = response.headers.toMultimap()
                val bodyBytes = response.body?.bytes() ?: ByteArray(0)
                CampusDirectResponse(
                    statusCode = response.code,
                    headers = headersMap,
                    body = bodyBytes,
                    networkGeneration = generation,
                    transportType = snapshot.transportType,
                    fakeIpDetected = fakeIpDetected && !requestHeadersStarted,
                )
            }
        } catch (error: IOException) {
            throw classifyFailure(
                error = error,
                snapshot = snapshot,
                requestGeneration = generation,
                // Only classify as fake_ip_detected if no exchange ever started sending headers,
                // preventing Dart from replaying non-idempotent POSTs after e.g. a 503 follow-up.
                fakeIpDetected = (fakeIpDetected || error is FakeIpDetectedException) && !requestHeadersStarted,
                wasCancelled = call.isCanceled(),
                requestHeadersStarted = requestHeadersStarted,
            )
        } catch (security: SecurityException) {
            selector.markVpnBypassBlocked(generation)
            throw CampusDirectTransportException(
                code = ERROR_VPN_POLICY_BLOCKED,
                message = "当前系统 VPN 策略禁止应用直连绕行",
                generation = generation,
                transportType = snapshot.transportType,
                vpnActive = snapshot.vpnActive,
                cause = security,
            )
        } finally {
            inFlightCalls.remove(request.requestId, call)
        }
    }

    fun cancel(requestId: String): Boolean {
        val call = inFlightCalls.remove(requestId) ?: return false
        call.cancel()
        return true
    }

    fun evictConnections() {
        val slotToClose: ClientSlot?
        synchronized(clientLock) {
            slotToClose = cachedSlot
            cachedSlot = null
        }
        slotToClose?.let { closeClientSlot(it) }
        for ((_, call) in inFlightCalls) {
            call.cancel()
        }
        inFlightCalls.clear()
    }

    /**
     * 四组排查与脱敏对比探测：在同一次快照中对比「物理直连绑定」与「系统默认路由」
     * 对 `newca.zjxu.edu.cn` 与 `jwzx.zjxu.edu.cn` 的真实可达性与跳向（仅保留
     * host+path，不泄露 query/ST/verify/Cookie）。
     */
    fun runDiagnostics(
        probeUrls: List<String> = DEFAULT_DIAGNOSTIC_TARGETS,
    ): Map<String, Any?> {
        val snapshot = selector.currentSnapshot()
        val probes = mutableListOf<Map<String, Any?>>()

        for (rawUrl in probeUrls) {
            val targetUri = parseAndValidateCampusUri(rawUrl)
            probes.add(
                runSingleDiagnosticProbe(
                    targetUri = targetUri,
                    routeMode = "native_direct_bound",
                    snapshot = snapshot,
                ),
            )
            probes.add(
                runSingleDiagnosticProbe(
                    targetUri = targetUri,
                    routeMode = "system_default_route",
                    snapshot = snapshot,
                ),
            )
        }

        return mapOf(
            "snapshot" to snapshot.toChannelMap(),
            "probes" to probes,
        )
    }

    private fun runSingleDiagnosticProbe(
        targetUri: URI,
        routeMode: String,
        snapshot: CampusNetworkSnapshot,
    ): Map<String, Any?> {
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
                getOrCreateClient(handle, snapshot.generation, transport)
                    .newBuilder()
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
                    client.newCall(req).execute().use { resp ->
                        statusCode = resp.code
                        rawLocation = resp.header("location")
                        if (hop == 0 && !rawLocation.isNullOrBlank()) {
                            redirectTarget = sanitizeLocationForDiagnostics(current, rawLocation)
                        }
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
        var oldSlotToClose: ClientSlot? = null
        val client = synchronized(clientLock) {
            val existing = cachedSlot
            if (existing != null &&
                existing.networkHandle == networkHandle &&
                existing.generation == generation
            ) {
                existing.client
            } else {
                oldSlotToClose = existing
                val created = OkHttpClient.Builder()
                    .proxy(Proxy.NO_PROXY)
                    .socketFactory(transport.socketFactory)
                    .followRedirects(false)
                    .followSslRedirects(false)
                    .cookieJar(CookieJar.NO_COOKIES)
                    .connectionPool(ConnectionPool(5, 30, TimeUnit.SECONDS))
                    .build()
                cachedSlot = ClientSlot(networkHandle, generation, created)
                created
            }
        }
        oldSlotToClose?.let { closeClientSlot(it) }
        return client
    }

    private fun evictIfGenerationChanged(newGeneration: Long) {
        val oldSlot: ClientSlot?
        synchronized(clientLock) {
            val existing = cachedSlot
            if (existing != null && existing.generation != newGeneration) {
                oldSlot = existing
                cachedSlot = null
            } else {
                oldSlot = null
            }
        }
        oldSlot?.let { closeClientSlot(it) }
    }

    private fun closeClientSlot(slot: ClientSlot) {
        runCatching { slot.client.connectionPool.evictAll() }
        runCatching { slot.client.dispatcher.executorService.shutdown() }
    }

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
        builder.method(upperMethod, requestBody)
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
        if (isVpnPolicyBlockedFailure(error, snapshot.vpnActive)) {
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
        const val ERROR_VPN_POLICY_BLOCKED = "vpn_policy_blocked"
        const val ERROR_FAKE_IP_DETECTED = "fake_ip_detected"
        const val ERROR_DNS_FAILED = "dns_failed"
        const val ERROR_NETWORK_UNAVAILABLE = "network_unavailable"
        const val ERROR_CONNECT_FAILED = "connect_failed"
        const val ERROR_TLS_FAILED = "tls_failed"
        const val ERROR_TIMEOUT = "timeout"
        const val ERROR_GENERATION_CHANGED = "generation_changed"
        const val ERROR_CANCELLED = "cancelled"
        const val ERROR_CLEARTEXT_BLOCKED = "cleartext_blocked"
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
