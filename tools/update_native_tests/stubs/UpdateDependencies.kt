package edu.zjxu.jxucampushub.platform.update

import android.content.Context
import java.io.File

internal object AppUpdateVerifier {
    sealed class Outcome {
        data class Verified(val versionName: String?, val digestChecked: Boolean) : Outcome()
        data class Failed(val reason: String, val message: String) : Outcome()
    }
    var verifyAction: (File) -> Outcome = { Outcome.Verified("1.0", false) }
    fun verify(context: Context, file: File, expectedSizeBytes: Long, expectedSha256: String?,
        expectedVersion: String?) = verifyAction(file)
}
internal object AppUpdateNotifications {
    var posts = 0
    fun postCompletion(context: Context, requestKey: String) { posts++ }
}

/** 宿主可控的磁盘余量：null = 读真实 usableSpace，非 null 覆盖（测试入队前闸门）。 */
internal object AppUpdateStorage {
    @Volatile var usableSpaceOverride: Long? = null
    fun usableSpaceBytes(dir: File): Long = usableSpaceOverride ?: dir.usableSpace
}
