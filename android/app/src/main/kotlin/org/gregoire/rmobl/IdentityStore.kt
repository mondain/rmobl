package org.gregoire.rmobl

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

private const val KEYSTORE = "AndroidKeyStore"
private const val KEY_ALIAS = "rmobl.ptt.identity"
private const val TRANSFORMATION = "AES/GCM/NoPadding"
private const val TAG_BITS = 128

/**
 * Keeps the push-to-talk identity, encrypted with a key that stays in the
 * Android Keystore. The file is left out of backups, since the key cannot be
 * restored with it. It holds the IV length, the IV and the ciphertext.
 */
class IdentityStore(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val file = AtomicFile(File(context.noBackupFilesDir, "ptt_identity"))
    private val main = Handler(Looper.getMainLooper())

    // One thread, so that reads and writes happen in order.
    private val worker = Executors.newSingleThreadExecutor()
    private val methods = MethodChannel(messenger, "org.gregoire.rmobl/identity")

    init {
        methods.setMethodCallHandler(this)
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
        worker.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "read" -> run(result) { read() }
            "write" -> {
                val secret = call.arguments as? ByteArray
                if (secret == null) {
                    result.error("argument", "Expected bytes", null)
                } else {
                    run(result) {
                        write(secret)
                        null
                    }
                }
            }
            "copy" -> {
                val text = call.arguments as? String
                if (text == null) {
                    result.error("argument", "Expected text", null)
                } else {
                    copy(text)
                    result.success(null)
                }
            }
            else -> result.notImplemented()
        }
    }

    /** Copies an exported key, marked so that Android does not preview it. */
    private fun copy(text: String) {
        val clip = ClipData.newPlainText("RMobl identity", text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            clip.description.extras = PersistableBundle().apply {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
        }
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
    }

    private fun run(result: MethodChannel.Result, work: () -> ByteArray?) {
        worker.execute {
            val outcome = runCatching(work)
            main.post {
                outcome.fold(
                    { result.success(it) },
                    { result.error("identity", it.toString(), null) },
                )
            }
        }
    }

    private fun read(): ByteArray? {
        if (!file.baseFile.exists()) return null
        val stored = file.readFully()
        val ivSize = stored[0].toInt()
        val key = checkNotNull(existingKey()) { "The identity key is missing" }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, stored, 1, ivSize))
        return cipher.doFinal(stored, 1 + ivSize, stored.size - 1 - ivSize)
    }

    private fun write(secret: ByteArray) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, existingKey() ?: createKey())
        val encrypted = cipher.doFinal(secret)
        val output = file.startWrite()
        try {
            output.write(cipher.iv.size)
            output.write(cipher.iv)
            output.write(encrypted)
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
    }

    private fun existingKey(): SecretKey? {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        return store.getKey(KEY_ALIAS, null) as SecretKey?
    }

    private fun createKey(): SecretKey {
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }
}
