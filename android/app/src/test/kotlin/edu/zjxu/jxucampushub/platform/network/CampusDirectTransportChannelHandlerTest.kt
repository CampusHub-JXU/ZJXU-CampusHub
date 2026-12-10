package edu.zjxu.jxucampushub.platform.network

import android.net.Network
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.FlutterException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress
import java.nio.ByteBuffer
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit.SECONDS
import java.util.concurrent.atomic.AtomicInteger
import javax.net.SocketFactory

class CampusDirectTransportChannelHandlerTest {
    private class Wire : BinaryMessenger, AutoCloseable {
        private val serial = Executors.newSingleThreadExecutor()
        private val codec = StandardMethodCodec.INSTANCE
        private var handler: BinaryMessenger.BinaryMessageHandler? = null
        val events = LinkedBlockingQueue<MethodCall>()
        var registrations = 0
            private set

        class Reply {
            val future = CompletableFuture<Any?>()
            val count = AtomicInteger()
            var errorDetails: Any? = null
            fun await(): Any? = future.get(5, SECONDS)
            fun status(): Int = (await() as Map<*, *>)["statusCode"] as Int
        }

        override fun makeBackgroundTaskQueue(options: BinaryMessenger.TaskQueueOptions) =
            object : BinaryMessenger.TaskQueue {}

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
            this.handler = handler
            if (handler != null) registrations++
        }

        override fun setMessageHandler(
            channel: String,
            handler: BinaryMessenger.BinaryMessageHandler?,
            taskQueue: BinaryMessenger.TaskQueue?,
        ) = setMessageHandler(channel, handler)

        override fun send(channel: String, message: ByteBuffer?) {
            events.add(codec.decodeMethodCall(checkNotNull(message).apply { flip() }))
        }

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) =
            send(channel, message)

        fun invoke(method: String, args: Map<String, Any?> = emptyMap()): Reply {
            val target = checkNotNull(handler)
            val reply = Reply()
            serial.execute {
                val message = codec.encodeMethodCall(MethodCall(method, args)).apply { flip() }
                target.onMessage(message) { envelope ->
                    reply.count.incrementAndGet()
                    reply.future.complete(try {
                        codec.decodeEnvelope(checkNotNull(envelope).apply { flip() })
                    } catch (error: FlutterException) {
                        reply.errorDetails = error.details
                        error.code
                    })
                }
            }
            return reply
        }

        override fun close() { serial.shutdownNow() }
    }

    private class Fixture(
        private val server: MockWebServer,
        post: (() -> Unit) -> Unit = { it() },
        maxOutstanding: Int = 80,
        lookup: (Long, String) -> List<InetAddress> = { _, host -> InetAddress.getAllByName(host).toList() },
    ) {
        var networkHandle = 4L
        private val selector = CampusNetworkSelector(object : CampusNetworkProvider {
            override fun currentPhysicalNetworks() = listOf(
                PhysicalNetworkDescriptor(networkHandle, "wifi", true, true, false),
            )
            override fun currentVpnState() = VpnEnvironmentState(false, false)
            override fun findNetworkByHandle(handle: Long): Network? = null
            override fun registerChangeListener(onChanged: () -> Unit) = AutoCloseable {}
        })
        private val client = CampusDirectHttpClient(
            selector,
            allowLoopbackForTests = true,
            testBoundTransportProvider = { handle ->
                object : BoundNetworkTransport {
                    override val socketFactory = SocketFactory.getDefault()
                    override fun lookup(hostname: String) = lookup(handle, hostname)
                }
            },
            maxOutstanding = maxOutstanding,
        )
        val handler = CampusDirectTransportChannelHandler(
            selector, client, post, listOf(server.url("/diagnostic").toString()),
        )

        fun switchNetwork() {
            networkHandle++
            selector.onEnvironmentMaybeChanged()
        }

        fun send(wire: Wire, path: String, id: String = path) = wire.invoke(
            "send", mapOf("requestId" to id, "url" to server.url(path).toString(), "receiveTimeoutMs" to 30_000),
        )
    }

    private class Gate(server: MockWebServer, blockedPath: String) : AutoCloseable {
        val reached = CountDownLatch(1)
        val release = CountDownLatch(1)

        init {
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    if (request.path == blockedPath) {
                        reached.countDown()
                        check(release.await(20, SECONDS))
                    }
                    return MockResponse().setBody("ok")
                }
            }
        }

        override fun close() = release.countDown()
    }

    @Test
    fun `a blocked send leaves the same serial channel free for send snapshot and cancel`() {
        MockWebServer().use { server ->
            Gate(server, "/slow").use { gate ->
                Wire().use { wire ->
                    val fixture = Fixture(server)
                    fixture.handler.register(wire)
                    val slow = fixture.send(wire, "/slow")
                    assertTrue(gate.reached.await(5, SECONDS))
                    assertEquals(200, fixture.send(wire, "/fast").status())
                    assertEquals(1L, (wire.invoke("getNetworkSnapshot").await() as Map<*, *>)["generation"])
                    assertEquals(true, wire.invoke("cancel", mapOf("requestId" to "/slow")).await())
                    assertEquals("cancelled", slow.await())
                    assertEquals(1, slow.count.get())
                    assertEquals(2, server.requestCount)
                }
            }
        }
    }

    @Test
    fun `blocked diagnostics leaves both send and snapshot free`() {
        MockWebServer().use { server ->
            Gate(server, "/diagnostic").use { gate ->
                Wire().use { wire ->
                    val fixture = Fixture(server)
                    fixture.handler.register(wire)
                    val diagnostics = wire.invoke("runDiagnostics")
                    assertTrue(gate.reached.await(5, SECONDS))
                    assertEquals(200, fixture.send(wire, "/business").status())
                    assertTrue(wire.invoke("getNetworkSnapshot").await() is Map<*, *>)
                    assertFalse(diagnostics.future.isDone)
                    gate.release.countDown()
                    assertEquals(2, ((diagnostics.await() as Map<*, *>)["probes"] as List<*>).size)
                }
            }
        }
    }

    @Test
    fun `switching during diagnostics aborts the probes and leaves business from the new network alive`() {
        MockWebServer().use { server ->
            Gate(server, "/diagnostic").use { gate ->
                Wire().use { wire ->
                    val fixture = Fixture(server)
                    fixture.handler.register(wire)
                    val old = wire.invoke("runDiagnostics")
                    assertTrue(gate.reached.await(5, SECONDS))
                    fixture.switchNetwork()
                    assertEquals("generation_changed", old.await())
                    val details = old.errorDetails as Map<*, *>
                    assertEquals(1L, details["attemptedGeneration"])
                    assertEquals(2L, details["generation"])
                    assertEquals(200, fixture.send(wire, "/business").status())
                    assertEquals(2, server.requestCount)
                    gate.release.countDown()
                    val current = wire.invoke("runDiagnostics").await() as Map<*, *>
                    assertEquals(2L, (current["snapshot"] as Map<*, *>)["generation"])
                    assertEquals(4, server.requestCount)
                }
            }
        }
    }

    @Test
    fun `old noncooperative DNS holds same-host slots but leaves control and another host available`() {
        MockWebServer().use { server ->
            repeat(12) { server.enqueue(MockResponse().setBody("ok")) }
            val oldDns = CountDownLatch(10)
            val release = CountDownLatch(1)
            val fixture = Fixture(server, lookup = { handle, _ ->
                if (handle == 4L) {
                    oldDns.countDown()
                    check(release.await(20, SECONDS))
                }
                listOf(InetAddress.getByName("127.0.0.1"))
            })
            Wire().use { wire ->
                fixture.handler.register(wire)
                fun sendTo(host: String, id: String) = wire.invoke("send", mapOf(
                    "requestId" to id, "url" to server.url("/$id").newBuilder().host(host).build().toString(),
                ))
                try {
                    val old = (1..10).map { sendTo("localhost", "old-$it") }
                    assertTrue(oldDns.await(5, SECONDS))
                    fixture.switchNetwork()
                    val current = sendTo("localhost", "new-same-host")
                    assertEquals(200, sendTo("127.0.0.1", "other").status())
                    assertEquals(2L, (wire.invoke("getNetworkSnapshot").await() as Map<*, *>)["generation"])
                    assertFalse(current.future.isDone)
                    assertEquals(1, server.requestCount)
                    release.countDown()
                    old.forEach { assertEquals("generation_changed", it.await()) }
                    assertEquals(200, current.status())
                    assertEquals(2, server.requestCount)
                } finally {
                    release.countDown()
                }
            }
        }
    }

    @Test
    fun `re-register retains the request and generation broadcasts reach both engines`() {
        MockWebServer().use { server ->
            Gate(server, "/slow").use { gate ->
                Wire().use { a -> Wire().use { b ->
                    val fixture = Fixture(server)
                    assertTrue(fixture.handler.register(a))
                    assertTrue(fixture.handler.register(b))
                    val retained = fixture.send(a, "/slow")
                    assertTrue(gate.reached.await(5, SECONDS))
                    assertFalse(fixture.handler.register(a))
                    assertEquals(1, a.registrations)
                    assertFalse(retained.future.isDone)
                    gate.release.countDown()
                    assertEquals(200, retained.status())
                    fixture.switchNetwork()
                    for (wire in listOf(a, b)) {
                        val event = checkNotNull(wire.events.poll(5, SECONDS))
                        assertEquals("onNetworkGenerationChanged", event.method)
                        assertEquals(2L, event.argument<Long>("generation"))
                    }
                } }
            }
        }
    }

    @Test
    fun `destroy drops a queued reply and cancels only the owning engine's requests`() {
        MockWebServer().use { server ->
            Gate(server, "/slow").use { gate ->
                Wire().use { a -> Wire().use { b ->
                    val main = LinkedBlockingQueue<() -> Unit>()
                    val fixture = Fixture(server, post = { main.add(it) })
                    fixture.handler.register(a)
                    fixture.handler.register(b)
                    val slowA = fixture.send(a, "/slow", id = "shared")
                    assertTrue(gate.reached.await(5, SECONDS))
                    val duplicate = fixture.send(a, "/duplicate", id = "shared")
                    checkNotNull(main.poll(5, SECONDS)).invoke()
                    assertEquals("invalid_args", duplicate.await())
                    val queuedA = fixture.send(a, "/completed")
                    val deliverA = checkNotNull(main.poll(5, SECONDS))
                    val bReply = fixture.send(b, "/other", id = "shared")
                    val deliverB = checkNotNull(main.poll(5, SECONDS))
                    fixture.handler.unregister(a)
                    deliverA()
                    assertEquals(0, queuedA.count.get())
                    deliverB()
                    assertEquals(200, bReply.status())
                    assertEquals(0, slowA.count.get())
                    assertEquals(3, server.requestCount)
                } }
            }
        }
    }

    @Test
    fun `a response already queued for the main thread is fenced by a subsequent network switch`() {
        MockWebServer().use { server ->
            Wire().use { wire ->
                server.enqueue(MockResponse().setBody("old"))
                val main = LinkedBlockingQueue<() -> Unit>()
                val fixture = Fixture(server, post = { main.add(it) })
                fixture.handler.register(wire)
                val reply = fixture.send(wire, "/completed")
                val deliver = checkNotNull(main.poll(5, SECONDS))
                fixture.switchNetwork()
                deliver()
                assertEquals("generation_changed", reply.await())
                assertEquals(1, reply.count.get())
            }
        }
    }

    @Test
    fun `admission overflow replies before slow requests finish and starts no overflow request`() {
        MockWebServer().use { server ->
            Gate(server, "/slow").use { gate ->
                Wire().use { wire ->
                    val fixture = Fixture(server, maxOutstanding = 1)
                    fixture.handler.register(wire)
                    val slow = fixture.send(wire, "/slow")
                    assertTrue(gate.reached.await(5, SECONDS))
                    assertEquals("transport_busy", fixture.send(wire, "/overflow").await())
                    assertEquals(1, server.requestCount)
                    gate.release.countDown()
                    assertEquals(200, slow.status())
                    assertEquals(200, fixture.send(wire, "/retry").status())
                }
            }
        }
    }
}
