package app.backwater.app

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import app.backwater.audio.AndroidAudioEngine
import app.backwater.audio.AudioEngine
import app.backwater.core.HttpTransport
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import okio.Path
import okio.Path.Companion.toOkioPath

/** A file whose key never leaves the secure hardware of the phone. */
class KeystoreFile(private val file: File, private val alias: String = "backwater.account") : SecretStore {
    private val key: SecretKey
        get() {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            (store.getKey(alias, null) as? SecretKey)?.let { return it }
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            generator.init(
                KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build(),
            )
            return generator.generateKey()
        }

    /** Null as well when the key is gone, as after a restore on another phone. Then the user signs in again. */
    override fun read(): String? = try {
        file.takeIf { it.isFile }?.readBytes()?.let { bytes ->
            val cipher = Cipher.getInstance(CIPHER)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, IV))
            cipher.doFinal(bytes, IV, bytes.size - IV).decodeToString()
        }
    } catch (_: IOException) {
        null
    } catch (_: GeneralSecurityException) {
        null
    }

    override fun write(secret: String?) {
        if (secret == null) {
            file.delete()
            return
        }
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val fresh = File(file.path + ".new")
        fresh.parentFile?.mkdirs()
        fresh.writeBytes(cipher.iv + cipher.doFinal(secret.encodeToByteArray()))
        if (!fresh.renameTo(file)) throw IOException("The account cannot be saved")
    }

    private companion object {
        const val CIPHER = "AES/GCM/NoPadding"
        const val IV = 12
    }
}

class AndroidPlatform(private val context: Context, override val version: String) : Platform {
    private val client = httpClient(version)

    override val dataFolder: Path = context.filesDir.toOkioPath()
    override val cacheFolder: Path = context.cacheDir.toOkioPath()
    override val transport: HttpTransport = OkHttpTransport(client)
    override val fetcher: FileFetcher = OkHttpFetcher(client)
    override val secrets: SecretStore = KeystoreFile(File(context.noBackupFilesDir, "account"))
    override val io: CoroutineDispatcher = Dispatchers.IO
    override val deviceName = "Android"
    override val isPhone = true
    /** What every phone since Android 8 can decode. The server converts the rest. */
    override val nativeSuffixes = setOf("mp3", "m4a", "m4b", "mp4", "aac", "flac", "wav", "ogg", "oga", "opus")

    private val connection = MutableStateFlow(Network())
    override val network: StateFlow<Network> get() = connection

    init {
        context.getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: android.net.Network, capabilities: NetworkCapabilities) {
                val isMobile = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) && !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                connection.value = Network(isConnected = true, isMobile = isMobile, name = network.toString())
            }

            override fun onLost(network: android.net.Network) {
                connection.value = Network(isConnected = false)
            }
        })
    }

    override fun openLink(url: String) = try {
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (_: ActivityNotFoundException) {
        // There is no browser. The address is on the screen.
    }

    /** The one that the controls of the system are connected to. */
    var engine: AndroidAudioEngine? = null
        private set

    override fun makeEngine(): AudioEngine = AndroidAudioEngine(context, "Backwater/$version").also { engine = it }
}
