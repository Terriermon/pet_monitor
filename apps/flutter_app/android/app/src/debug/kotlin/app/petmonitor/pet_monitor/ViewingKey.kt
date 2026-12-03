package app.petmonitor.pet_monitor

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey

// Only a device-keyed verifier is persisted, outside Android backup.
internal class ViewingKey(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "viewing-key.v1"))
    private val alias = "pet_monitor_viewing_verifier_v1"
    val configured get() = file.baseFile.exists()

    private fun digest(token: String): ByteArray {
        require(Regex("[0-9a-f]{64}").matches(token))
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val secret = store.getKey(alias, null) as? SecretKey ?: KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore"
        ).run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                .setDigests(KeyProperties.DIGEST_SHA256).build())
            generateKey()
        }
        return Mac.getInstance("HmacSHA256").run {
            init(secret)
            doFinal(token.toByteArray(Charsets.US_ASCII))
        }
    }

    fun save(token: String) {
        val verifier = digest(token)
        val out = file.startWrite()
        try { out.write(verifier); file.finishWrite(out) }
        catch (e: Exception) { file.failWrite(out); throw e }
    }

    fun accepts(token: String?): Boolean =
        configured && token != null && runCatching {
            MessageDigest.isEqual(file.readFully(), digest(token))
        }.getOrDefault(false)
}
