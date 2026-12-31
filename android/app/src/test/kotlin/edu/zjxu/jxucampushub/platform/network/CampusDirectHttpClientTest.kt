package edu.zjxu.jxucampushub.platform.network

import android.net.Network
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.SocketFactory

class CampusDirectHttpClientTest {
    private val session = CampusDirectHttpClient.Session()

    private fun CampusDirectHttpClient.send(request: CampusDirectRequest): CampusDirectResponse {
        val response = CompletableFuture<Result<CampusDirectResponse>>()
        enqueueSend(session, request) { response.complete(it) }
        return response.get(20, TimeUnit.SECONDS).getOrThrow()
    }

    private class TestProvider : CampusNetworkProvider {
        var physicalNetworks: List<PhysicalNetworkDescriptor> = listOf(
            PhysicalNetworkDescriptor(
                handle = 7L,
                transportType = AndroidCampusNetworkProvider.TRANSPORT_WIFI,
                validated = true,
                hasIpv4 = true,
                hasIpv6 = false,
            ),
        )
        var vpnState = VpnEnvironmentState(vpnActive = false, defaultNetworkIsVpn = false)
        private var cb: (() -> Unit)? = null

        override fun currentPhysicalNetworks(): List<PhysicalNetworkDescriptor> = physicalNetworks
        override fun currentVpnState(): VpnEnvironmentState = vpnState
        override fun findNetworkByHandle(handle: Long): Network? = null
        override fun registerChangeListener(onChanged: () -> Unit): AutoCloseable {
            cb = onChanged
            return AutoCloseable { cb = null }
        }

        fun fireChange() {
            cb?.invoke()
        }
    }

    private class FakeBoundTransport(
        private val lookupImpl: (String) -> List<InetAddress> = { host ->
            InetAddress.getAllByName(host).toList()
        },
        override val socketFactory: SocketFactory = SocketFactory.getDefault(),
    ) : BoundNetworkTransport {
        override fun lookup(hostname: String): List<InetAddress> = lookupImpl(hostname)
    }

    @Test
    fun `sends request, preserves multi Set-Cookie, and does not follow 302 redirects`() {
        MockWebServer().use { server ->
            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .addHeader("Set-Cookie", "JSESSIONID=abc; Path=/; HttpOnly")
                    .addHeader("Set-Cookie", "route=r1; Path=/")
                    .addHeader("Location", "https://jwzx.zjxu.edu.cn/jwglxt/zfssologin?verify=secret")
                    .setBody("redirect body"),
            )
            server.start()

            val provider = TestProvider()
            val selector = CampusNetworkSelector(provider).apply { start() }
            val client = CampusDirectHttpClient(
                selector = selector,
                allowLoopbackForTests = true,
                testBoundTransportProvider = { FakeBoundTransport() },
            )

            val response = client.send(
                CampusDirectRequest(
                    requestId = "req-1",
                    method = "GET",
                    url = server.url("/cas/login").toString(),
                    headers = mapOf("Accept" to listOf("text/html")),
                    body = null,
                    connectTimeoutMs = 5_000,
                    receiveTimeoutMs = 5_000,
                ),
            )

            assertEquals(302, response.statusCode)
            val setCookies = response.headers.entries
                .first { it.key.equals("Set-Cookie", ignoreCase = true) }
                .value
            assertEquals(2, setCookies.size)
            assertEquals("JSESSIONID=abc; Path=/; HttpOnly", setCookies[0])
            assertEquals("route=r1; Path=/", setCookies[1])
            assertEquals("redirect body", String(response.body))
            assertFalse(response.fakeIpDetected)
        }
    }

    @Test
    fun `detects Clash mihomo IPv4 and IPv6 Fake-IP DNS and fails with fake_ip_detected`() {
        assertTrue(CampusDirectHttpClient.isFakeIpAddress(InetAddress.getByName("198.18.0.12")))
        assertTrue(CampusDirectHttpClient.isFakeIpAddress(InetAddress.getByName("198.19.255.254")))
        assertTrue(CampusDirectHttpClient.isFakeIpAddress(InetAddress.getByName("fc00::1")))
        assertFalse(CampusDirectHttpClient.isFakeIpAddress(InetAddress.getByName("223.5.5.5")))

        val provider = TestProvider()
        val selector = CampusNetworkSelector(provider).apply { start() }
        val client = CampusDirectHttpClient(
            selector = selector,
            allowLoopbackForTests = true,
            testBoundTransportProvider = {
                FakeBoundTransport(
                    lookupImpl = { listOf(InetAddress.getByName("198.18.0.5")) },
                )
            },
        )

        val ex = assertThrows(CampusDirectTransportException::class.java) {
            client.send(
                CampusDirectRequest(
                    requestId = "req-fake",
                    method = "GET",
                    url = "https://jwzx.zjxu.edu.cn/jwglxt/",
                    headers = emptyMap(),
                    body = null,
                    connectTimeoutMs = 3_000,
                    receiveTimeoutMs = 3_000,
                ),
            )
        }
        assertEquals(CampusDirectHttpClient.ERROR_FAKE_IP_DETECTED, ex.code)
        assertTrue(ex.fakeIpDetected)
    }

    @Test
    fun `rejects non-campus hosts`() {
        val provider = TestProvider()
        val selector = CampusNetworkSelector(provider).apply { start() }
        val client = CampusDirectHttpClient(
            selector = selector,
            allowLoopbackForTests = false,
            testBoundTransportProvider = { FakeBoundTransport() },
        )

        assertThrows(IllegalArgumentException::class.java) {
            client.send(
                CampusDirectRequest(
                    requestId = "req-ext",
                    method = "GET",
                    url = "https://api.openai.com/v1/models",
                    headers = emptyMap(),
                    body = null,
                    connectTimeoutMs = 3_000,
                    receiveTimeoutMs = 3_000,
                ),
            )
        }
    }

    @Test
    fun `cancellation by requestId aborts in-flight call cleanly`() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            server.start()

            val provider = TestProvider()
            val selector = CampusNetworkSelector(provider).apply { start() }
            val client = CampusDirectHttpClient(
                selector = selector,
                allowLoopbackForTests = true,
                testBoundTransportProvider = { FakeBoundTransport() },
            )

            val executor = Executors.newSingleThreadExecutor()
            val started = CountDownLatch(1)
            val future = executor.submit<CampusDirectTransportException?> {
                started.countDown()
                try {
                    client.send(
                        CampusDirectRequest(
                            requestId = "req-cancel",
                            method = "GET",
                            url = server.url("/jwglxt/").toString(),
                            headers = emptyMap(),
                            body = null,
                            connectTimeoutMs = 10_000,
                            receiveTimeoutMs = 10_000,
                        ),
                    )
                    null
                } catch (ex: CampusDirectTransportException) {
                    ex
                }
            }

            assertTrue(started.await(2, TimeUnit.SECONDS))
            assertNotNull(server.takeRequest(5, TimeUnit.SECONDS))
            assertTrue(client.cancel(session, "req-cancel"))
            val caught = future.get(5, TimeUnit.SECONDS)
            executor.shutdownNow()

            assertNotNull(caught)
            assertEquals(CampusDirectHttpClient.ERROR_CANCELLED, caught!!.code)
        }
    }

    @Test
    fun `switch retires a blocked old call and a late eviction leaves current call running`() {
        val oldSeen = CountDownLatch(1)
        val newSeen = CountDownLatch(1)
        val release = CountDownLatch(1)
        MockWebServer().use { server ->
            server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
                override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): MockResponse {
                    (if (request.path == "/old") oldSeen else newSeen).countDown()
                    check(release.await(15, TimeUnit.SECONDS))
                    return MockResponse().setBody("ok")
                }
            }
            val provider = TestProvider()
            val selector = CampusNetworkSelector(provider).apply { start() }
            val client = CampusDirectHttpClient(selector, true, { FakeBoundTransport() })
            val worker = Executors.newFixedThreadPool(2)
            fun request(path: String) = CampusDirectRequest(
                path, "GET", server.url(path).toString(), emptyMap(), null, 5_000, 15_000,
            )
            try {
                val old = worker.submit<String?> {
                    try {
                        client.send(request("/old"))
                        null
                    } catch (error: CampusDirectTransportException) {
                        error.code
                    }
                }
                assertTrue(oldSeen.await(5, TimeUnit.SECONDS))
                provider.physicalNetworks = listOf(provider.physicalNetworks.single().copy(handle = 8L))
                provider.fireChange()
                val current = worker.submit<Int> { client.send(request("/new")).statusCode }
                assertTrue(newSeen.await(5, TimeUnit.SECONDS))
                val oldCode = old.get(5, TimeUnit.SECONDS)
                assertTrue(oldCode == "cancelled" || oldCode == "generation_changed")
                client.retireOlderThan(2)
                release.countDown()
                assertEquals(200, current.get(5, TimeUnit.SECONDS))
                assertEquals(2, server.requestCount)
            } finally {
                release.countDown()
                worker.shutdownNow()
            }
        }
    }

    @Test
    fun `early cancel and stale or future generations never send`() {
        MockWebServer().use { server ->
            val provider = TestProvider()
            val selector = CampusNetworkSelector(provider).apply { start() }
            val client = CampusDirectHttpClient(selector, true, { FakeBoundTransport() })
            val request = CampusDirectRequest(
                "req", "POST", server.url("/write").toString(), emptyMap(), byteArrayOf(1), 5_000, 5_000,
            )
            assertFalse(client.cancel(session, request.requestId))
            assertEquals("cancelled", assertThrows(CampusDirectTransportException::class.java) {
                client.send(request)
            }.code)
            provider.physicalNetworks = listOf(provider.physicalNetworks.single().copy(handle = 8L))
            provider.fireChange()
            for (expected in listOf(1L, 3L)) {
                val error = assertThrows(CampusDirectTransportException::class.java) {
                    client.send(request.copy(expectedGeneration = expected))
                }
                assertEquals("generation_changed", error.code)
                assertEquals(2L, error.generation)
                assertEquals(false, error.requestHeadersStarted)
            }
            assertEquals(0, server.requestCount)
        }
    }

    @Test
    fun `cancel or switch while preparing prevents any old request from being sent`() {
        for (cancel in listOf(true, false)) {
            MockWebServer().use { server ->
                val preparing = CountDownLatch(1)
                val release = CountDownLatch(1)
                val provider = TestProvider()
                val selector = CampusNetworkSelector(provider).apply { start() }
                val client = CampusDirectHttpClient(selector, true, { handle ->
                    if (handle == 7L) {
                        preparing.countDown()
                        check(release.await(10, TimeUnit.SECONDS))
                    }
                    FakeBoundTransport()
                })
                val old = CompletableFuture<Result<CampusDirectResponse>>()
                val request = CampusDirectRequest(
                    "pending", "POST", server.url("/write").toString(), emptyMap(), byteArrayOf(1), 5_000, 5_000,
                )
                try {
                    client.enqueueSend(session, request) { old.complete(it) }
                    assertTrue(preparing.await(5, TimeUnit.SECONDS))
                    if (cancel) {
                        assertTrue(client.cancel(session, request.requestId))
                    } else {
                        provider.physicalNetworks = listOf(provider.physicalNetworks.single().copy(handle = 8L))
                        provider.fireChange()
                        server.enqueue(MockResponse().setBody("current"))
                        val current = client.send(request.copy(requestId = "current", expectedGeneration = 2L))
                        assertEquals(2L, current.networkGeneration)
                        assertEquals(1, server.requestCount)
                    }
                    release.countDown()
                    val error = old.get(5, TimeUnit.SECONDS).exceptionOrNull() as CampusDirectTransportException
                    assertEquals(if (cancel) "cancelled" else "generation_changed", error.code)
                    assertEquals(false, error.requestHeadersStarted)
                    assertEquals(if (cancel) 0 else 1, server.requestCount)
                } finally {
                    release.countDown()
                }
            }
        }
    }

    @Test
    fun `closing a session aborts its call and preserves the same request ID in another session`() {
        MockWebServer().use { server ->
            val started = CountDownLatch(2)
            val release = CountDownLatch(1)
            server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
                override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): MockResponse {
                    started.countDown()
                    check(release.await(15, TimeUnit.SECONDS))
                    return MockResponse().setBody("ok")
                }
            }
            val selector = CampusNetworkSelector(TestProvider()).apply { start() }
            val client = CampusDirectHttpClient(selector, true, { FakeBoundTransport() })
            val otherSession = CampusDirectHttpClient.Session()
            val request = CampusDirectRequest(
                "same", "GET", server.url("/").toString(), emptyMap(), null, 5_000, 15_000,
            )
            val a = CompletableFuture<Result<CampusDirectResponse>>()
            val b = CompletableFuture<Result<CampusDirectResponse>>()
            try {
                client.enqueueSend(session, request) { a.complete(it) }
                client.enqueueSend(otherSession, request) { b.complete(it) }
                assertTrue(started.await(5, TimeUnit.SECONDS))
                client.cancelForSession(session)
                val failure = a.get(5, TimeUnit.SECONDS).exceptionOrNull() as CampusDirectTransportException
                assertEquals("cancelled", failure.code)
                assertFalse(b.isDone)
                release.countDown()
                assertEquals(200, b.get(5, TimeUnit.SECONDS).getOrThrow().statusCode)
                assertEquals(2, server.requestCount)
            } finally {
                release.countDown()
            }
        }
    }

    @Test
    fun `validation and IPv6 completion do not interrupt a call to the same network`() {
        MockWebServer().use { server ->
            val reached = CountDownLatch(1)
            val release = CountDownLatch(1)
            server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
                override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): MockResponse {
                    reached.countDown()
                    check(release.await(10, TimeUnit.SECONDS))
                    return MockResponse().setBody("ok")
                }
            }
            val provider = TestProvider().apply {
                physicalNetworks = listOf(physicalNetworks.single().copy(validated = false))
            }
            val selector = CampusNetworkSelector(provider).apply { start() }
            val client = CampusDirectHttpClient(selector, true, { FakeBoundTransport() })
            val response = CompletableFuture<Result<CampusDirectResponse>>()
            try {
                client.enqueueSend(session, CampusDirectRequest(
                    "running", "GET", server.url("/").toString(), emptyMap(), null, 5_000, 15_000,
                )) { response.complete(it) }
                assertTrue(reached.await(5, TimeUnit.SECONDS))
                provider.physicalNetworks = listOf(provider.physicalNetworks.single().copy(validated = true, hasIpv6 = true))
                provider.fireChange()
                assertEquals(1L, selector.currentGeneration)
                assertTrue(selector.currentSnapshot().validated)
                assertTrue(selector.currentSnapshot().hasIpv6)
                release.countDown()
                assertEquals(200, response.get(5, TimeUnit.SECONDS).getOrThrow().statusCode)
            } finally {
                release.countDown()
            }
        }
    }

    @Test
    fun `network generation change invalidates old generation and security exception marks vpn_policy_blocked`() {
        val provider = TestProvider().apply {
            vpnState = VpnEnvironmentState(vpnActive = true, defaultNetworkIsVpn = true)
        }
        val selector = CampusNetworkSelector(provider).apply { start() }
        val client = CampusDirectHttpClient(
            selector = selector,
            allowLoopbackForTests = true,
            testBoundTransportProvider = {
                FakeBoundTransport(
                    lookupImpl = {
                        throw SecurityException("Disallowed by lockdown VPN")
                    },
                )
            },
        )

        val ex = assertThrows(CampusDirectTransportException::class.java) {
            client.send(
                CampusDirectRequest(
                    requestId = "req-vpn",
                    method = "GET",
                    url = "https://newca.zjxu.edu.cn/cas/login",
                    headers = emptyMap(),
                    body = null,
                    connectTimeoutMs = 3_000,
                    receiveTimeoutMs = 3_000,
                ),
            )
        }
        assertEquals(CampusDirectHttpClient.ERROR_VPN_POLICY_BLOCKED, ex.code)
        assertEquals(
            CampusNetworkSelector.BYPASS_POLICY_BLOCKED,
            selector.currentSnapshot().vpnBypassPolicyStatus,
        )

        // 切换到底层蜂窝网：代次递增、清除旧连接池与阻塞标记。
        provider.physicalNetworks = listOf(
            PhysicalNetworkDescriptor(
                handle = 99L,
                transportType = AndroidCampusNetworkProvider.TRANSPORT_CELLULAR,
                validated = true,
                hasIpv4 = true,
                hasIpv6 = true,
            ),
        )
        provider.fireChange()
        assertEquals(2L, selector.currentGeneration)
        assertEquals(
            CampusNetworkSelector.BYPASS_AVAILABLE,
            selector.currentSnapshot().vpnBypassPolicyStatus,
        )
    }

    @Test
    fun `cleartext whitelist allows jwc CAS callback only and keeps other http campus hosts unchanged`() {
        assertTrue(
            CampusDirectHttpClient.isCleartextRequestAllowed(
                "jwc.zjxu.edu.cn",
                "/system/resource/code/auth/clogin.jsp",
            ),
        )
        assertFalse(
            CampusDirectHttpClient.isCleartextRequestAllowed(
                "jwc.zjxu.edu.cn",
                "/list.jsp",
            ),
        )
        assertFalse(
            CampusDirectHttpClient.isCleartextRequestAllowed(
                "newca.zjxu.edu.cn",
                "/cas/login",
            ),
        )
        assertTrue(
            CampusDirectHttpClient.isCleartextRequestAllowed(
                "jkjy.zjxu.edu.cn",
                "/weixin/login.jsp",
            ),
        )
        assertFalse(
            CampusDirectHttpClient.isCleartextRequestAllowed(
                "sub.ecard.zjxu.edu.cn",
                "/",
            ),
        )
        for (removedHost in listOf("job.zjxu.edu.cn", "jdxljk.zjxu.edu.cn", "sjjx.zjxu.edu.cn")) {
            assertFalse(
                CampusDirectHttpClient.isCleartextRequestAllowed(removedHost, "/"),
                "removed cleartext host $removedHost must be rejected",
            )
        }
    }

    @Test
    fun `http jwc list page is rejected before any socket with cleartext_blocked`() {
        val provider = TestProvider()
        val selector = CampusNetworkSelector(provider).apply { start() }
        val client = CampusDirectHttpClient(
            selector = selector,
            allowLoopbackForTests = false,
            testBoundTransportProvider = { FakeBoundTransport() },
        )

        val ex = assertThrows(CampusDirectTransportException::class.java) {
            client.send(
                CampusDirectRequest(
                    requestId = "req-jwc-list",
                    method = "GET",
                    url = "http://jwc.zjxu.edu.cn/list.jsp?urltype=tree.TreeTempUrl",
                    headers = emptyMap(),
                    body = null,
                    connectTimeoutMs = 3_000,
                    receiveTimeoutMs = 3_000,
                ),
            )
        }
        assertEquals(CampusDirectHttpClient.ERROR_CLEARTEXT_BLOCKED, ex.code)
    }

    @Test
    fun `Android cleartext UnknownServiceException is classified as cleartext_blocked`() {
        val provider = TestProvider()
        val selector = CampusNetworkSelector(provider).apply { start() }
        val client = CampusDirectHttpClient(
            selector = selector,
            allowLoopbackForTests = true,
            testBoundTransportProvider = { FakeBoundTransport() },
        )
        val error = java.net.UnknownServiceException(
            "CLEARTEXT communication to jwc.zjxu.edu.cn not permitted by network security policy",
        )
        val classified = client.classifyFailure(
            error = error,
            snapshot = selector.currentSnapshot(),
            requestGeneration = selector.currentGeneration,
            fakeIpDetected = false,
            wasCancelled = false,
        )
        assertEquals(CampusDirectHttpClient.ERROR_CLEARTEXT_BLOCKED, classified.code)
    }

    @Test
    fun `cleartext whitelist allows zhx 8443 CAS callback path`() {
        assertTrue(
            CampusDirectHttpClient.isCleartextRequestAllowed(
                "zhx.zjxu.edu.cn",
                "/api/wap/cas_login_back",
            ),
        )
        assertFalse(
            CampusDirectHttpClient.isCleartextRequestAllowed(
                "zhx.zjxu.edu.cn",
                "/api/other",
            ),
        )
    }

    @Test
    fun `sanitizeLocationForDiagnostics strips query parameters and tickets`() {
        val sanitized = CampusDirectHttpClient.sanitizeLocationForDiagnostics(
            java.net.URI("https://newca.zjxu.edu.cn/cas/login"),
            "http://jwzx.zjxu.edu.cn/jwglxt/zfssologin;jsessionid=SECRET?verify=TOKEN&userName=123456",
        )
        assertEquals("http://jwzx.zjxu.edu.cn/jwglxt/zfssologin", sanitized)
    }

    @Test
    fun `initial fake ip lookup fails with fake_ip_detected and zero server requests`() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(200).setBody("ok"))
            server.start()

            val provider = TestProvider()
            val selector = CampusNetworkSelector(provider).apply { start() }
            val client = CampusDirectHttpClient(
                selector = selector,
                allowLoopbackForTests = true,
                testBoundTransportProvider = {
                    FakeBoundTransport(
                        lookupImpl = { _ ->
                            listOf(java.net.InetAddress.getByAddress(byteArrayOf(198.toByte(), 18, 0, 2)))
                        },
                    )
                },
            )

            val fakeIpUrl = server.url("/jwglxt/login").toString().replace("127.0.0.1", "localhost")
            val ex = assertThrows(CampusDirectTransportException::class.java) {
                client.send(
                    CampusDirectRequest(
                        requestId = "req-fakeip-init",
                        method = "POST",
                        url = fakeIpUrl,
                        headers = emptyMap(),
                        body = "a=1".toByteArray(),
                        connectTimeoutMs = 3_000,
                        receiveTimeoutMs = 3_000,
                    ),
                )
            }
            assertEquals(CampusDirectHttpClient.ERROR_FAKE_IP_DETECTED, ex.code)
            assertEquals(0, server.requestCount)
            assertEquals(false, ex.requestHeadersStarted)
        }
    }

    @Test
    fun `503 retry after zero never resends a non-idempotent POST`() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(503).setHeader("Retry-After", "0"))
            server.enqueue(MockResponse().setResponseCode(200))
            server.start()
            val selector = CampusNetworkSelector(TestProvider()).apply { start() }
            val client = CampusDirectHttpClient(
                selector, allowLoopbackForTests = true,
                testBoundTransportProvider = { FakeBoundTransport() },
            )
            val result = client.send(CampusDirectRequest(
                "no-replay", "POST", server.url("/submit").toString(), emptyMap(),
                "a=1".toByteArray(), 3000, 3000,
            ))
            assertEquals(1, server.requestCount)
            assertEquals(503, result.statusCode)
            assertEquals("a=1", server.takeRequest().body.readUtf8())
        }
    }

    @Test
    fun `503 retry after zero never resends a bodyless write`() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(503).setHeader("Retry-After", "0"))
            server.enqueue(MockResponse().setResponseCode(200))
            server.start()
            val client = CampusDirectHttpClient(
                CampusNetworkSelector(TestProvider()).apply { start() }, allowLoopbackForTests = true,
                testBoundTransportProvider = { FakeBoundTransport() },
            )
            val result = assertThrows(CampusDirectTransportException::class.java) {
                client.send(CampusDirectRequest(
                    "no-replay-bodyless", "DELETE", server.url("/submit").toString(), emptyMap(),
                    null, 3000, 3000,
                ))
            }
            assertEquals(1, server.requestCount)
            assertEquals(CampusDirectHttpClient.ERROR_REPLAY_BLOCKED, result.code)
            assertEquals(true, result.requestHeadersStarted)
        }
    }

    @Test
    fun `fake ip after 503 retry follow-up does not classify as fake_ip_detected`() {
        MockWebServer().use { server ->
            server.enqueue(
                MockResponse()
                    .setResponseCode(503)
                    .setHeader("Retry-After", "0")
                    .setHeader("Connection", "close"),
            )
            server.start()

            val provider = TestProvider()
            val selector = CampusNetworkSelector(provider).apply { start() }
            var lookupCount = 0
            val client = CampusDirectHttpClient(
                selector = selector,
                allowLoopbackForTests = true,
                testBoundTransportProvider = {
                    FakeBoundTransport(
                        lookupImpl = {
                            lookupCount++
                            if (lookupCount == 1) {
                                listOf(java.net.InetAddress.getByName("127.0.0.1"))
                            } else {
                                listOf(java.net.InetAddress.getByAddress(byteArrayOf(198.toByte(), 18, 0, 2)))
                            }
                        },
                    )
                },
            )

            val followUpUrl = server.url("/jwglxt/login").toString().replace("127.0.0.1", "localhost")
            val ex = assertThrows(CampusDirectTransportException::class.java) {
                client.send(
                    CampusDirectRequest(
                        requestId = "req-fakeip-followup",
                        method = "GET",
                        url = followUpUrl,
                        headers = emptyMap(),
                        body = null,
                        connectTimeoutMs = 3_000,
                        receiveTimeoutMs = 3_000,
                    ),
                )
            }
            assertEquals(1, server.requestCount)
            assertFalse(CampusDirectHttpClient.ERROR_FAKE_IP_DETECTED == ex.code)
        }
    }
}
