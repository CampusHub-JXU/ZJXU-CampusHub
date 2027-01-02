package edu.zjxu.jxucampushub.platform.auth

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SharedAuthCallerPolicyTest {
    @Test
    fun `owner package is allowed`() {
        assertTrue(
            SharedAuthCallerPolicy.allows(
                SharedAuthCallerPolicy.OWNER_PACKAGE,
                listOf(SharedAuthCallerPolicy.OWNER_PACKAGE),
            ),
        )
    }

    @Test
    fun `pinned debug package is allowed for the production owner`() {
        assertTrue(
            SharedAuthCallerPolicy.allows(
                SharedAuthCallerPolicy.OWNER_PACKAGE,
                listOf(SharedAuthCallerPolicy.DEBUG_PACKAGE),
            ),
        )
    }

    @Test
    fun `other apps signed with the same debug certificate are denied`() {
        assertFalse(
            SharedAuthCallerPolicy.allows(
                SharedAuthCallerPolicy.OWNER_PACKAGE,
                listOf("com.example.other.debug"),
            ),
        )
        assertFalse(SharedAuthCallerPolicy.allows(SharedAuthCallerPolicy.OWNER_PACKAGE, null))
        assertFalse(SharedAuthCallerPolicy.allows(SharedAuthCallerPolicy.OWNER_PACKAGE, emptyList()))
    }
}
