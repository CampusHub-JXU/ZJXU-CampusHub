package edu.zjxu.jxucampushub.platform.update

import com.github.sisong.HPatch
import java.io.File

internal interface DeltaPatchEngine {
    fun patch(baseApkPath: String, patchPath: String, outApkPath: String): Int
}

internal object NativeDeltaPatchEngine : DeltaPatchEngine {
    override fun patch(baseApkPath: String, patchPath: String, outApkPath: String): Int =
        HPatch.patch(baseApkPath, patchPath, outApkPath, 4L * 1024L * 1024L, 1, true)
}

/**
 * 原生 HDiffPatch 增量合成执行器。
 *
 * 仅作用于传入的私有临时输出文件，不修改已安装的 `baseApk`。
 * 合成成功后仍须由 [AppUpdateVerifier] 完成目标 SHA-256、签名与版本校验。
 */
internal object AppUpdateDeltaPatcher {
    @Volatile
    internal var engine: DeltaPatchEngine = NativeDeltaPatchEngine

    fun applyPatch(baseApk: File, patchFile: File, outputApk: File): Boolean {
        if (!baseApk.isFile || !patchFile.isFile) return false
        if (outputApk.exists()) {
            outputApk.delete()
        }
        val code = try {
            engine.patch(baseApk.absolutePath, patchFile.absolutePath, outputApk.absolutePath)
        } catch (_: Throwable) {
            return false
        }
        return code == 0 && outputApk.isFile && outputApk.length() > 0L
    }
}
