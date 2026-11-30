package org.gregoire.rmobl

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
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
import java.io.ByteArrayOutputStream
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
private const val PICK_REQUEST = 0x524e
private const val FILE_LIMIT = 64 * 1024 * 1024

/**
 * Keeps the push-to-talk identity, encrypted with a key that stays in the
 * Android Keystore. The file is left out of backups, since the key cannot be
 * restored with it. It holds the IV length, the IV and the ciphertext.
 *
 * Also reads the file the user chooses to import an identity from.
 */
class IdentityStore(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val file = AtomicFile(File(activity.noBackupFilesDir, "ptt_identity"))
    private var picking: MethodChannel.Result? = null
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
            "pick" -> pick(result)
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
        activity.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
    }

    private fun pick(result: MethodChannel.Result) {
        if (picking != null) {
            result.error("busy", "A file is already being chosen", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
        try {
            picking = result
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (error: ActivityNotFoundException) {
            picking = null
            result.error("picker", error.toString(), null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_REQUEST) return
        val result = picking ?: return
        picking = null
        val chosen = data?.data
        if (resultCode != Activity.RESULT_OK || chosen == null) {
            result.success(null)
        } else {
            run(result) { readChosen(chosen) }
        }
    }

    private fun readChosen(uri: Uri): ByteArray {
        val input = checkNotNull(activity.contentResolver.openInputStream(uri)) {
            "The file cannot be opened"
        }
        return input.use {
            val contents = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = it.read(buffer)
                if (read < 0) break
                check(contents.size() + read <= FILE_LIMIT) { "The file is too large" }
                contents.write(buffer, 0, read)
            }
            contents.toByteArray()
        }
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
