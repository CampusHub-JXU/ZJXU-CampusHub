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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.SocketFactory

class CampusDirectHttpClientTest {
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
            Thread.sleep(100)
            client.cancel("req-cancel")
            val caught = future.get(5, TimeUnit.SECONDS)
            executor.shutdownNow()

            assertNotNull(caught)
            assertEquals(CampusDirectHttpClient.ERROR_CANCELLED, caught!!.code)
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
                        method = "POST",
                        url = followUpUrl,
                        headers = emptyMap(),
                        body = "a=1".toByteArray(),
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
