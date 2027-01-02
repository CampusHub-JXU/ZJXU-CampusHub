package edu.zjxu.jxucampushub.platform.auth

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.Binder
import android.os.Bundle
import android.util.Base64
import java.io.File
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Release-owned encrypted storage accessed only by the pinned debug signer. */
class SharedAuthStoreProvider : ContentProvider() {
    private lateinit var database: SharedAuthDatabase

    override fun onCreate(): Boolean {
        database = SharedAuthDatabase(requireNotNull(context))
        return true
    }

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        val providerContext = requireNotNull(context)
        providerContext.enforceCallingPermission(
            PERMISSION,
            "Caller is not authorized to access shared auth state",
        )
        val callingPackages = callingPackages(providerContext)
        if (!SharedAuthCallerPolicy.allows(providerContext.packageName, callingPackages)) {
            throw SecurityException("Caller package is not authorized to access shared auth state")
        }
        val db = database.writableDatabase
        return when (method) {
            "read" -> read(db, requireKey(arg))
            "write" -> {
                write(db, requireSecretKey(arg), requireNotNull(extras).getString("value"))
                Bundle().apply { putBoolean("available", true) }
            }
            "delete" -> {
                db.delete(TABLE, "name = ?", arrayOf(requireSecretKey(arg)))
                Bundle().apply { putBoolean("available", true) }
            }
            "readImage" -> readImage(db)
            "readImageVersion" -> readImageVersion(db)
            "writeImage" -> writeImage(db, requireNotNull(extras))
            "sealSessionEnvelope" -> transformSessionEnvelope(arg, extras, seal = true)
            "openSessionEnvelope" -> transformSessionEnvelope(arg, extras, seal = false)
            else -> throw IllegalArgumentException("Unsupported shared auth operation")
        }
    }

    private fun transformSessionEnvelope(
        domain: String?,
        extras: Bundle?,
        seal: Boolean,
    ): Bundle {
        val scope = requireNotNull(domain)
        require(scope in SESSION_DOMAINS) { "Invalid auth session domain" }
        val value = requireNotNull(extras?.getString("value"))
        require(value.length <= MAX_SESSION_LENGTH) { "Auth session value is too large" }
        val transformed = if (seal) {
            val encrypted = encrypt(scope, value)
            Base64.encodeToString(encrypted.nonce + encrypted.ciphertext, Base64.NO_WRAP)
        } else {
            val payload = Base64.decode(value, Base64.NO_WRAP)
            require(payload.size >= GCM_NONCE_LENGTH + GCM_TAG_LENGTH) {
                "Invalid auth session ciphertext"
            }
            decrypt(
                scope,
                EncryptedValue(
                    payload.copyOfRange(0, GCM_NONCE_LENGTH),
                    payload.copyOfRange(GCM_NONCE_LENGTH, payload.size),
                ),
            )
        }
        return Bundle().apply {
            putBoolean("available", true)
            putString("value", transformed)
        }
    }

    private fun read(db: SQLiteDatabase, key: String): Bundle = Bundle().apply {
        val encrypted = db.query(TABLE, arrayOf("nonce", "ciphertext"), "name = ?", arrayOf(key), null, null, null).use { cursor ->
            if (!cursor.moveToFirst()) null else EncryptedValue(cursor.getBlob(0), cursor.getBlob(1))
        }
        putBoolean("available", true)
        putBoolean("present", encrypted != null)
        putBoolean("allowLegacyMigration", isOwnerCall())
        if (encrypted != null) putString("value", decrypt(key, encrypted))
    }

    private fun writeImage(db: SQLiteDatabase, extras: Bundle): Bundle {
        val expected = extras.getLong("expectedVersion")
        val raw = requireNotNull(extras.getString("value"))
        require(raw.length <= MAX_VALUE_LENGTH) { "Shared auth image is too large" }
        db.beginTransaction()
        try {
            val current = db.rawQuery("SELECT version FROM image_meta WHERE id = 1", null).use { cursor ->
                if (cursor.moveToFirst()) cursor.getLong(0) else 0L
            }
            if (current != expected) return Bundle().apply {
                putBoolean("available", true)
                putBoolean("written", false)
                putLong("version", current)
            }
            store(db, IMAGE_KEY, raw)
            val next = current + 1
            db.execSQL("INSERT OR REPLACE INTO image_meta (id, version) VALUES (1, ?)", arrayOf(next))
            db.setTransactionSuccessful()
            return Bundle().apply {
                putBoolean("available", true)
                putBoolean("written", true)
                putLong("version", next)
            }
        } finally {
            db.endTransaction()
        }
    }

    private fun readImageVersion(db: SQLiteDatabase): Bundle {
        val version = readImageVersionValue(db)
        return Bundle().apply {
            putBoolean("available", true)
            putBoolean("allowLegacyMigration", isOwnerCall())
            putLong("version", version)
        }
    }

    private fun readImageVersionValue(db: SQLiteDatabase): Long =
        db.rawQuery("SELECT version FROM image_meta WHERE id = 1", null).use { cursor ->
            if (cursor.moveToFirst()) cursor.getLong(0) else 0L
        }

    private fun readImage(db: SQLiteDatabase): Bundle {
        db.beginTransaction()
        try {
            val version = readImageVersionValue(db)
            val stored = read(db, IMAGE_KEY)
            val result = Bundle().apply {
                putBoolean("available", true)
                putBoolean("allowLegacyMigration", isOwnerCall())
                putLong("version", version)
                if (stored.getBoolean("present")) putString("value", stored.getString("value"))
            }
            db.setTransactionSuccessful()
            return result
        } finally {
            db.endTransaction()
        }
    }

    private fun store(db: SQLiteDatabase, key: String, value: String?) {
        val cleartext = value ?: ""
        require(cleartext.length <= MAX_VALUE_LENGTH) { "Shared auth value is too large" }
        val encrypted = encrypt(key, cleartext)
        db.insertWithOnConflict(TABLE, null, ContentValues().apply {
            put("name", key)
            put("nonce", encrypted.nonce)
            put("ciphertext", encrypted.ciphertext)
        }, SQLiteDatabase.CONFLICT_REPLACE)
    }

    private fun write(db: SQLiteDatabase, key: String, value: String?) {
        store(db, key, value)
    }

    private fun requireKey(key: String?): String {
        val value = key?.trim().orEmpty()
        require(value.isNotEmpty() && value.length <= 256 && KEY_PREFIXES.any(value::startsWith)) {
            "Invalid shared auth key"
        }
        return value
    }

    private fun requireSecretKey(key: String?): String {
        val value = requireKey(key)
        require(value != IMAGE_KEY) { "Reserved shared auth key" }
        return value
    }

    private fun encrypt(key: String, value: String): EncryptedValue {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        return EncryptedValue(cipher.iv, cipher.doFinal(value.toByteArray(Charsets.UTF_8)))
    }

    private fun decrypt(key: String, value: EncryptedValue): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, value.nonce))
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        return String(cipher.doFinal(value.ciphertext), Charsets.UTF_8)
    }

    private fun secretKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build())
            generateKey()
        }
    }

    private fun callingPackages(providerContext: Context): List<String>? =
        providerContext.packageManager.getPackagesForUid(Binder.getCallingUid())?.toList()

    private fun isOwnerCall(): Boolean {
        val providerContext = context ?: return false
        val owner = providerContext.packageName
        return callingPackages(providerContext)?.contains(owner) == true
    }

    override fun query(uri: android.net.Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?) = null
    override fun getType(uri: android.net.Uri): String? = null
    override fun insert(uri: android.net.Uri, values: ContentValues?) = throw UnsupportedOperationException()
    override fun delete(uri: android.net.Uri, selection: String?, selectionArgs: Array<out String>?) = throw UnsupportedOperationException()
    override fun update(uri: android.net.Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = throw UnsupportedOperationException()

    private data class EncryptedValue(val nonce: ByteArray, val ciphertext: ByteArray)

    private class SharedAuthDatabase(context: Context) : SQLiteOpenHelper(
        context,
        File(context.noBackupFilesDir, "shared_auth.db").absolutePath,
        null,
        1,
    ) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE secrets (name TEXT PRIMARY KEY NOT NULL, nonce BLOB NOT NULL, ciphertext BLOB NOT NULL)")
            db.execSQL("CREATE TABLE image_meta (id INTEGER PRIMARY KEY CHECK(id = 1), version INTEGER NOT NULL)")
        }
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
    }

    private companion object {
        const val TABLE = "secrets"
        const val PERMISSION = "edu.zjxu.jxucampushub.permission.SHARED_AUTH_STORE"
        const val KEY_ALIAS = "campushub_shared_auth_v1"
        val KEY_PREFIXES = setOf("zjxu_", "qzxy_")
        const val IMAGE_KEY = "zjxu_auth_session_image_v3"
        const val MAX_VALUE_LENGTH = 512 * 1024
        const val MAX_SESSION_LENGTH = 4096
        const val GCM_NONCE_LENGTH = 12
        const val GCM_TAG_LENGTH = 16
        val SESSION_DOMAINS = setOf("session/unified", "session/academic")
    }
}
