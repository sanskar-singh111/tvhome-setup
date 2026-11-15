package io.github.sanskar_singh111.tvsetup

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Secrets (the ADB key) kept with Android's Keystore: an AES-256 key that is made inside the Keystore and never leaves
 * it encrypts each secret with AES-GCM, and only the encrypted copy (IV and ciphertext) is stored, in the app's private
 * preferences. Without the Keystore key the stored copy is useless, so it can't be read off a backup or another phone;
 * the app also opts out of backups (allowBackup, data_extraction_rules).
 */
class SecretBox(context: Context) {
    private val prefs = context.getSharedPreferences("tvsetup-secrets", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        gen.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return gen.generateKey()
    }

    /** The secret, or null when there is none. A stored copy the Keystore can no longer open is removed. */
    fun read(name: String): String? {
        val stored = prefs.getString(name, null) ?: return null
        return try {
            val bytes = Base64.decode(stored, Base64.NO_WRAP)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV_LENGTH))
            String(cipher.doFinal(bytes, IV_LENGTH, bytes.size - IV_LENGTH), Charsets.UTF_8)
        } catch (e: javax.crypto.AEADBadTagException) {
            // Encrypted with a key that is gone (the app's data restored elsewhere): nothing can open it.
            prefs.edit().remove(name).commit()
            null
        } catch (e: java.security.InvalidKeyException) {
            prefs.edit().remove(name).commit()
            null
        }
    }

    fun write(name: String, value: String) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val iv = cipher.iv
        check(iv.size == IV_LENGTH) { "unexpected IV length ${iv.size}" }
        val out = iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        // commit, not apply: the Dart side reads the secret back straight away to check it before wiping the old file.
        check(prefs.edit().putString(name, Base64.encodeToString(out, Base64.NO_WRAP)).commit()) { "not saved" }
    }

    fun delete(name: String) {
        prefs.edit().remove(name).commit()
    }

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val ALIAS = "tvsetup-secrets"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_LENGTH = 12
    }
}
