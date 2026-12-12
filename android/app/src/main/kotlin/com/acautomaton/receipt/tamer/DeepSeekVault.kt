package com.acautomaton.receipt.tamer

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The non-exportable key never leaves Android Keystore. The ciphertext is
 * outside shared preferences, application exports and Android backup. */
internal object DeepSeekVault {
    private const val ALIAS = "receipt_tamer.deepseek.v1"
    private const val ANDROID_KEY_STORE = "AndroidKeyStore"
    private const val CIPHER = "AES/GCM/NoPadding"
    private const val IV_LENGTH = 12

    fun register(context: Context, messenger: BinaryMessenger) {
        val file = AtomicFile(File(context.noBackupFilesDir, "deepseek.v1"))
        MethodChannel(
            messenger,
            "com.acautomaton.receipt.tamer/deepseek",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                // Multiple Flutter engines may use this process. Serialize the
                // entire transaction because AtomicFile has no locking.
                synchronized(this) {
                    when (call.method) {
                        "read" -> result.success(read(file))
                        "write" -> {
                            write(file, call.arguments as String)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            } catch (_: Exception) {
                // Never forward key material, ciphertext or provider details.
                result.error("vault_unavailable", "设备密钥存储不可用", null)
            }
        }
    }

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance(ANDROID_KEY_STORE).apply { load(null) }
        val existing = store.getKey(ALIAS, null)
        if (existing is SecretKey) return existing
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEY_STORE)
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    private fun decrypt(payload: ByteArray): String {
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, payload, 0, IV_LENGTH))
        return String(cipher.doFinal(payload, IV_LENGTH, payload.size - IV_LENGTH), Charsets.UTF_8)
    }

    private fun read(file: AtomicFile): String? {
        val data = try {
            file.readFully()
        } catch (e: FileNotFoundException) {
            if (file.baseFile.exists()) throw e
            return null
        }
        return decrypt(data)
    }

    private fun write(file: AtomicFile, value: String) {
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        check(cipher.iv.size == IV_LENGTH)
        val payload = cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        check(decrypt(payload) == value)
        val output = file.startWrite()
        try {
            output.write(payload)
            output.fd.sync()
            file.finishWrite(output)
        } catch (e: Exception) {
            file.failWrite(output)
            throw e
        }
    }
}
