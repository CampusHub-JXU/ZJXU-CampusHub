package edu.zjxu.jxucampushub.platform.network

import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit.SECONDS

class SessionImagePublicationTest {
    @Test
    fun `cancel before replacement rejects the staged image`() {
        val publication = SessionImagePublication { false }
        assertTrue(publication.cancel())
        assertThrows(SessionImagePublication.Cancelled::class.java) {
            publication.commit { fail("must not replace") }
        }
    }

    @Test
    fun `cancel after replacement admits the committed result`() {
        val worker = Executors.newFixedThreadPool(2)
        val insideRename = CountDownLatch(1)
        val release = CountDownLatch(1)
        val publication = SessionImagePublication { false }
        try {
            val commit = worker.submit {
                publication.commit {
                    insideRename.countDown()
                    check(release.await(5, SECONDS))
                }
            }
            assertTrue(insideRename.await(5, SECONDS))
            val cancel = worker.submit<Boolean> { publication.cancel() }
            release.countDown()
            commit.get(5, SECONDS)
            assertFalse(cancel.get(5, SECONDS))
        } finally {
            release.countDown()
            worker.shutdownNow()
        }
    }
}
