package edu.zjxu.jxucampushub.platform

import edu.zjxu.campus_engine_channels.CampusEngineChannelsPlugin
import io.flutter.plugin.common.BinaryMessenger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicInteger

class CampusEngineChannelsPluginTest {
    private class Messenger : BinaryMessenger {
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) = Unit

        override fun send(channel: String, message: ByteBuffer?) = Unit

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
    }

    @Test
    fun `each engine attaches and detaches its own channel set`() {
        val attaches = AtomicInteger()
        val detaches = AtomicInteger()
        val host = object : CampusEngineChannelsPlugin.Host {
            override fun attachCampusChannels(messenger: BinaryMessenger): Runnable {
                attaches.incrementAndGet()
                return Runnable { detaches.incrementAndGet() }
            }
        }

        val first = CampusEngineChannelsPlugin.attachHost(host, Messenger())
        val second = CampusEngineChannelsPlugin.attachHost(host, Messenger())
        assertNotSame(first, second)
        assertEquals(2, attaches.get())

        first.run()
        assertTrue(detaches.get() == 1)
        second.run()
        assertEquals(2, detaches.get())
    }
}
