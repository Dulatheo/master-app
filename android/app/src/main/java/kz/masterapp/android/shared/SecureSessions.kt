package kz.masterapp.android.shared

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.serialization.encodeToString
import kz.masterapp.core.*
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Only encrypted, server-scoped session envelopes are persisted; excluded from Android backup. */
class SecureSessions(context: Context) : SessionStore {
    private val prefs = context.getSharedPreferences("sessions", Context.MODE_PRIVATE)
    private val alias = "masterapp.session.v1"
    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun storageKey(server: String) = MessageDigest.getInstance("SHA-256").digest(server.toByteArray()).joinToString("") { "%02x".format(it) }
    override fun read(server: String): Session? {
        val encrypted = prefs.getString(storageKey(server), null) ?: return null
        return try {
            val parts = encrypted.split(':')
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)))
            cipher.updateAAD(server.toByteArray())
            wireJson.decodeFromString<Session>(cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)).decodeToString())
        } catch (e: Exception) { throw ApiFailure(key = "backend.keychain") }
    }
    override fun write(server: String, session: Session?) {
        try {
            val editor = prefs.edit()
            if (session == null) editor.remove(storageKey(server)) else {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, key()); cipher.updateAAD(server.toByteArray())
                val data = cipher.doFinal(wireJson.encodeToString(session).toByteArray())
                editor.putString(storageKey(server), Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(data, Base64.NO_WRAP))
            }
            if (!editor.commit()) throw IllegalStateException("Session storage failed")
        } catch (e: Exception) { throw ApiFailure(key = "backend.keychain") }
    }
}
