package edu.zjxu.jxucampushub.platform.update

import android.net.Uri

/**
 * 应用内受管 APK 更新的固定通道协议与输入校验。
 *
 * 与 Dart 侧 `lib/core/update/apk_update_controller.dart` 的
 * `ApkUpdateProtocol` / `ApkUpdatePhase` / `ApkUpdateFailureReason`
 * **lockstep**：通道名、方法名、字段名、上限、phase / reason wire code
 * （即 Dart 枚举名）必须同步修改。
 *
 * 安全不变量：
 * - 只接受三种固定形态的可信资产 URL，绝不接受任意下载镜像 / 主机 / 仓库：
 *   1. GitHub 规范形态
 *      `https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/<tag>/<apk>`；
 *   2. EdgeOne gh-proxy：**精确、区分大小写**的前缀
 *      `https://edgeone.gh-proxy.org/` 后紧跟 1 的完整 URL；
 *   3. Cloudflare R2 自有域名 `https://download.fhfanshu.xyz/<tag>/<apk>`
 *      （主机整串精确比较，恰好两段路径）。
 *   主机一律精确相等比较：无通配符、无 `endsWith` / `contains` 主机匹配；
 *   下载完成后的 SHA-256 / 包名 / 签名 / versionCode 校验与来源无关，仍是安装闸门；
 * - 拒绝 userinfo / 端口 / query / fragment / 编码路径穿越 / 嵌套解码分隔符；
 * - 文件名必须与 URL 解码后的最后一段完全一致，且为安全 `.apk` 名。
 */
internal object AppUpdateContract {
    const val CHANNEL = "edu.zjxu.jxucampushub/app_update"

    const val METHOD_IS_SUPPORTED = "isSupported"
    const val METHOD_START_DOWNLOAD = "startDownload"
    const val METHOD_QUERY_ACTIVE_UPDATE = "queryActiveUpdate"
    const val METHOD_CANCEL_ACTIVE_UPDATE = "cancelActiveUpdate"
    const val METHOD_SWITCH_SOURCE = "switchSource"
    const val METHOD_REQUEST_INSTALL = "requestInstall"
    const val METHOD_OPEN_INSTALL_PERMISSION_SETTINGS = "openInstallPermissionSettings"
    const val METHOD_GET_INSTALLED_APK_INFO = "getInstalledApkInfo"

    const val TRUSTED_SCHEME = "https"
    const val TRUSTED_HOST = "github.com"
    const val TRUSTED_OWNER = "CampusHub-JXU"
    const val TRUSTED_REPO = "ZJXU-CampusHub"
    const val SEGMENT_RELEASES = "releases"
    const val SEGMENT_DOWNLOAD = "download"

    /** EdgeOne gh-proxy 镜像前缀（精确、区分大小写；其后必须紧跟 GitHub 规范 URL）。 */
    const val TRUSTED_MIRROR_PREFIX = "https://edgeone.gh-proxy.org/"

    /** Cloudflare R2 自有下载域名（主机整串精确比较）。 */
    const val TRUSTED_R2_HOST = "download.fhfanshu.xyz"

    /** [CanonicalAsset.source] 取值。 */
    const val SOURCE_GITHUB = "github"
    const val SOURCE_EDGEONE = "edgeone"
    const val SOURCE_R2 = "r2"
    const val SOURCE_TEST = "test"
    const val SOURCE_DELTA = "delta"
    val SOURCES = setOf(SOURCE_GITHUB, SOURCE_EDGEONE, SOURCE_R2, SOURCE_TEST)
    val FALLBACK_SOURCES = SOURCES + SOURCE_DELTA
    val SWITCH_REQUEST_REASONS = setOf("connectTimeout", "stalled", "slow", "paused")
    val SWITCH_REASONS = SWITCH_REQUEST_REASONS + "failed"

    const val MAX_URL_LENGTH = 2048
    const val MAX_VERSION_LENGTH = 64
    const val MAX_FILE_NAME_LENGTH = 256
    const val MAX_REQUEST_KEY_LENGTH = 320
    const val MAX_ABI_LENGTH = 32

    /** 单个受管 APK 的硬上限，避免恶意 / 异常清单触发超大下载。 */
    const val MAX_APK_BYTES = 512L * 1024 * 1024

    /** 差分合成额外预留的安全磁盘余量（32 MiB）。 */
    const val DELTA_FREE_SPACE_HEADROOM_BYTES = 32L * 1024 * 1024

    /** 完整 APK 入队前的安全磁盘余量（与差分同档，32 MiB）。 */
    const val FULL_APK_FREE_SPACE_HEADROOM_BYTES = DELTA_FREE_SPACE_HEADROOM_BYTES

    /** 应用外部私有目录下的受管子目录（DownloadManager 目标）。 */
    const val MANAGED_SUBDIR = "updates"

    /** 受管文件名的稳定前缀（便于清理时只认自己的文件；与归属判定同源）。 */
    const val MANAGED_FILE_PREFIX = AppUpdateOwnership.MANAGED_FILE_PREFIX

    const val NOTIFICATION_CHANNEL_ID = "app_update"
    const val NOTIFICATION_CHANNEL_NAME = "更新下载完成"
    const val NOTIFICATION_ID_COMPLETION = 0x7A42

    /** FileProvider authority 后缀；实际 authority = `${applicationId}.app_update_files`。 */
    const val FILE_PROVIDER_SUFFIX = ".app_update_files"

    /** 供原生持久化受管请求 id（下载完成后广播 / PendingIntent 只携带它）。 */
    const val EXTRA_REQUEST_KEY = "app_update_request_key"

    fun fileProviderAuthority(packageName: String): String =
        "$packageName$FILE_PROVIDER_SUFFIX"

    data class CanonicalAsset(
        val url: String,
        val tag: String,
        val fileName: String,
        /** `github` | `edgeone` | `r2`；仅供诊断，归属 / 精确 URL 匹配仍只看 [url]。 */
        val source: String = SOURCE_GITHUB,
    )

    /**
     * 严格解析可信资产 URL（GitHub / EdgeOne gh-proxy / R2 自有域名三种固定形态）；
     * 任何不符合的输入返回 null。`url` 字段始终是（trim 后的）完整原始字符串。
     *
     * 与 Dart `ApkUpdateUrlPolicy` 等价（原生侧再次校验，绝不信任 Dart 输入）。
     */
    fun parseCanonicalAssetUrl(raw: String?, allowTestOrigin: Boolean = false): CanonicalAsset? =
        parseAssetUrl(raw, allowTestOrigin = allowTestOrigin, allowDeltaPatch = false)

    fun parseCanonicalAssetUrl(
        raw: String?,
        allowTestOrigin: Boolean,
        allowDeltaPatch: Boolean,
    ): CanonicalAsset? =
        parseAssetUrl(raw, allowTestOrigin = allowTestOrigin, allowDeltaPatch = allowDeltaPatch)

    private fun parseAssetUrl(
        raw: String?,
        allowTestOrigin: Boolean,
        allowDeltaPatch: Boolean,
    ): CanonicalAsset? {
        val value = raw?.trim().orEmpty()
        if (value.isEmpty() || value.length > MAX_URL_LENGTH) return null
        fun isAllowedFile(name: String): Boolean =
            if (allowDeltaPatch) isSafeAssetFileName(name) else isSafeApkFileName(name)

        // 唯一明文例外：只由 manager 的 FLAG_DEBUGGABLE 门控，不影响生产白名单。
        if (allowTestOrigin) {
            val test = parseUri(value) ?: return null
            if (test.scheme == "http" && test.host == "10.0.2.2" && test.port in 1024..65535 &&
                test.userInfo == null && test.query == null && test.fragment == null) {
                val segments = test.pathSegments
                if (segments.size != 2 || !isSafePathSegment(segments[0]) || !isAllowedFile(segments[1])) return null
                // Android Uri 会忽略空路径段；拒绝重复 / 尾部斜杠，确保恰好两段。
                if (value.substringAfter("://").substringAfter('/').split('/').size != 2) return null
                return CanonicalAsset(value, segments[0], segments[1], SOURCE_TEST)
            }
        }

        // 镜像：精确区分大小写前缀；其后必须紧跟 **小写** GitHub 规范 URL
        //（比单独形态 1 更严：内层 scheme / host 也不接受大小写变体）。
        if (value.startsWith(TRUSTED_MIRROR_PREFIX)) {
            val inner = value.substring(TRUSTED_MIRROR_PREFIX.length)
            if (!inner.startsWith("$TRUSTED_SCHEME://$TRUSTED_HOST/")) return null
            // 整串也必须无 query / fragment / userinfo / 端口（前缀已固定主机）。
            val outer = parseUri(value) ?: return null
            if (!outer.userInfo.isNullOrEmpty() || outer.port != -1) return null
            if (!outer.fragment.isNullOrEmpty() || !outer.query.isNullOrEmpty()) return null
            val github = parseGithubAsset(inner, allowDeltaPatch) ?: return null
            return CanonicalAsset(
                url = value,
                tag = github.first,
                fileName = github.second,
                source = SOURCE_EDGEONE,
            )
        }

        val uri = parseUri(value) ?: return null
        if (uri.scheme?.lowercase() != TRUSTED_SCHEME) return null
        if (!uri.userInfo.isNullOrEmpty()) return null
        if (uri.port != -1) return null
        if (!uri.fragment.isNullOrEmpty()) return null
        if (!uri.query.isNullOrEmpty()) return null

        return when (uri.host?.lowercase()) {
            TRUSTED_HOST -> {
                val github = parseGithubAsset(value, allowDeltaPatch) ?: return null
                CanonicalAsset(
                    url = value,
                    tag = github.first,
                    fileName = github.second,
                    source = SOURCE_GITHUB,
                )
            }
            TRUSTED_R2_HOST -> {
                // 恰好 `/<tag>/<apk|hdiff>` 两段，绝不接受多余段。
                val segments = uri.pathSegments
                if (segments.size != 2) return null
                val tag = segments[0]
                val fileName = segments[1]
                if (!isSafePathSegment(tag) || !isAllowedFile(fileName)) return null
                CanonicalAsset(url = value, tag = tag, fileName = fileName, source = SOURCE_R2)
            }
            else -> null
        }
    }

    private fun parseUri(value: String): Uri? = try {
        Uri.parse(value)
    } catch (_: Exception) {
        null
    }

    /** 形态 1（GitHub 规范 URL）解析，返回 (tag, fileName)；任何偏差返回 null。 */
    private fun parseGithubAsset(
        value: String,
        allowDeltaPatch: Boolean = false,
    ): Pair<String, String>? {
        if (value.isEmpty() || value.length > MAX_URL_LENGTH) return null
        val uri = parseUri(value) ?: return null

        if (uri.scheme?.lowercase() != TRUSTED_SCHEME) return null
        if (!uri.userInfo.isNullOrEmpty()) return null
        if (uri.port != -1) return null
        if (!uri.fragment.isNullOrEmpty()) return null
        if (!uri.query.isNullOrEmpty()) return null
        if (uri.host?.lowercase() != TRUSTED_HOST) return null

        // pathSegments 已解码：`%2e%2e` → `..`、`%2f` → `/` 会被下面拒绝。
        val segments = uri.pathSegments
        if (segments.size != 6) return null
        if (segments[0] != TRUSTED_OWNER) return null
        if (segments[1] != TRUSTED_REPO) return null
        if (segments[2] != SEGMENT_RELEASES || segments[3] != SEGMENT_DOWNLOAD) return null

        val tag = segments[4]
        val fileName = segments[5]
        val okFile = if (allowDeltaPatch) isSafeAssetFileName(fileName) else isSafeApkFileName(fileName)
        if (!isSafePathSegment(tag) || !okFile) return null
        return tag to fileName
    }

    /** 路径段不得为空 / `.` / `..`，不得含分隔符或控制字符。 */
    fun isSafePathSegment(segment: String): Boolean {
        if (segment.isEmpty() || segment == "." || segment == "..") return false
        if (segment.length > MAX_FILE_NAME_LENGTH) return false
        return segment.none { isUnsafeChar(it) }
    }

    /** 只接受安全 `.apk` 文件名（无分隔符 / 控制字符 / `..` / 转义）。 */
    fun isSafeApkFileName(name: String): Boolean {
        if (name.isEmpty() || name.length > MAX_FILE_NAME_LENGTH) return false
        if (!name.lowercase().endsWith(".apk")) return false
        if (name == "." || name == ".." || name.contains("..")) return false
        return name.none { isUnsafeChar(it) }
    }

    /** 只接受安全 `.hdiff` 差分补丁文件名。 */
    fun isSafePatchFileName(name: String): Boolean {
        if (name.isEmpty() || name.length > MAX_FILE_NAME_LENGTH) return false
        if (!name.lowercase().endsWith(".hdiff")) return false
        if (name == "." || name == ".." || name.contains("..")) return false
        return name.none { isUnsafeChar(it) }
    }

    /** 接受安全 `.apk` 或 `.hdiff` 资产文件名。 */
    fun isSafeAssetFileName(name: String): Boolean =
        isSafeApkFileName(name) || isSafePatchFileName(name)

    private fun isUnsafeChar(ch: Char): Boolean =
        ch == '/' || ch == '\\' || ch == '%' || ch.code < 0x20 || ch.code == 0x7f

    /** 规范化 releaseVersion：去 `v` 前缀与 `+build` 后缀；空串返回空。 */
    fun normalizeVersion(value: String?): String {
        var normalized = value?.trim().orEmpty()
        if (normalized.startsWith("v") || normalized.startsWith("V")) {
            normalized = normalized.substring(1)
        }
        val plus = normalized.indexOf('+')
        if (plus >= 0) normalized = normalized.substring(0, plus)
        return normalized.trim()
    }

    /** SHA-256 规范化：接受裸 64 hex 或 `sha256:` 前缀，统一小写；非法返回 null。 */
    fun normalizeSha256(raw: String?): String? {
        var value = raw?.trim().orEmpty()
        if (value.isEmpty()) return null
        if (value.lowercase().startsWith("sha256:")) {
            value = value.substring("sha256:".length).trim()
        }
        if (value.length != 64) return null
        if (!value.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) return null
        return value.lowercase()
    }
}

/** phase wire code（= Dart `ApkUpdatePhase` 枚举名）。 */
internal object AppUpdatePhase {
    const val IDLE = "idle"
    const val ENQUEUED = "enqueued"
    const val DOWNLOADING = "downloading"
    const val PAUSED = "paused"
    const val VERIFYING = "verifying"
    const val PATCHING = "patching"
    const val READY_TO_INSTALL = "readyToInstall"
    const val PERMISSION_REQUIRED = "permissionRequired"
    const val INSTALLER_OPENED = "installerOpened"
    const val FAILED = "failed"
    const val RECONCILE_REQUIRED = "reconcileRequired"
    const val CLEANUP_PENDING = "cleanupPending"
    const val CANCELED = "canceled"
    const val UNAVAILABLE = "unavailable"
}

/** reason wire code（= Dart `ApkUpdateFailureReason` 枚举名）。 */
internal object AppUpdateReason {
    const val UNKNOWN = "unknown"
    const val UNSUPPORTED = "unsupported"
    const val UNTRUSTED_ASSET = "untrustedAsset"
    const val NETWORK = "network"
    const val STORAGE_INSUFFICIENT = "storageInsufficient"
    const val VERIFICATION_FAILED = "verificationFailed"
    const val SIGNATURE_MISMATCH = "signatureMismatch"
    const val PACKAGE_MISMATCH = "packageMismatch"
    const val VERSION_NOT_NEWER = "versionNotNewer"
    const val ABI_UNSUPPORTED = "abiUnsupported"
    const val PERMISSION_DENIED = "permissionDenied"
    const val INSTALLER_UNAVAILABLE = "installerUnavailable"
    const val NATIVE_ERROR = "nativeError"
}

/** 通道错误码（不含 PII；Dart 侧 `safeInvoke` 按平台异常降级）。 */
internal object AppUpdateErrors {
    const val INVALID_ARGS = "invalid_args"
    const val UNTRUSTED_ASSET = "untrusted_asset"
    const val STORAGE = "storage_unavailable"
}

internal class AppUpdateException(
    val category: String,
    message: String,
) : Exception(message)
