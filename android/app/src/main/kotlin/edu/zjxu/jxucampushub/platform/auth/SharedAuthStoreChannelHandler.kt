package edu.zjxu.jxucampushub.platform.auth

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class SharedAuthStoreChannelHandler(private val context: Context) {
    fun register(messenger: BinaryMessenger): MethodChannel {
        return MethodChannel(messenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                try {
                    val operation = when (call.method) {
                        "read" -> "read"
                        "write" -> "write"
                        "delete" -> "delete"
                        "readImage" -> "readImage"
                        "readImageVersion" -> "readImageVersion"
                        "writeImage" -> "writeImage"
                        "sealSessionEnvelope" -> "sealSessionEnvelope"
                        "openSessionEnvelope" -> "openSessionEnvelope"
                        else -> {
                            result.notImplemented()
                            return@setMethodCallHandler
                        }
                    }
                    if (context.packageName.endsWith(".dev") && Build.VERSION.SDK_INT < 31) {
                        result.success(mapOf("available" to false))
                        return@setMethodCallHandler
                    }
                    val extras = Bundle().apply {
                        call.argument<String>("value")?.let { putString("value", it) }
                        call.argument<Number>("expectedVersion")?.let {
                            putLong("expectedVersion", it.toLong())
                        }
                    }
                    val authority = if (context.packageName.endsWith(".dev")) {
                        RELEASE_AUTHORITY
                    } else {
                        "${context.packageName}.shared_auth"
                    }
                    if (context.packageManager.resolveContentProvider(authority, 0) == null) {
                        result.success(mapOf("available" to false))
                        return@setMethodCallHandler
                    }
                    val response = context.contentResolver.call(
                        Uri.parse("content://$authority"),
                        operation,
                        call.argument("key"),
                        extras,
                    )
                    if (response == null) {
                        result.success(mapOf("available" to false))
                    } else {
                        result.success(response.toMap())
                    }
                } catch (error: SecurityException) {
                    result.error("shared_auth_denied", "Shared auth store access denied", null)
                } catch (error: Exception) {
                    result.error("shared_auth_failure", error.javaClass.simpleName, null)
                }
            }
        }
    }

    private fun Bundle.toMap(): Map<String, Any?> = keySet().associateWith { key -> get(key) }

    companion object {
        const val CHANNEL = "edu.zjxu.jxucampushub/shared_auth_store"
        private const val RELEASE_AUTHORITY = "edu.zjxu.jxucampushub.shared_auth"
    }
}
