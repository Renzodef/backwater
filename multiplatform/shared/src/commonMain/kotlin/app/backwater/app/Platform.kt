package app.backwater.app

import app.backwater.audio.AudioEngine
import app.backwater.core.HttpTransport
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.flow.StateFlow
import okio.FileSystem
import okio.IOException
import okio.Path

/** The network as the system sees it. Whether the server answers is another question. */
data class Network(
    val isConnected: Boolean = true,
    val isMobile: Boolean = false,
    /** Another value on another network, where the server may have another address. */
    val name: String = "",
)

/** Keeps one small secret where other programs cannot read it. */
interface SecretStore {
    fun read(): String?
    fun write(secret: String?)
}

/** The server answered with something that is not a file, and will do so again. */
class RefusedFileException(message: String, val status: Int = 200) : IOException(message)

/** Brings a file from the server to the device. Throws an [IOException] when it does not arrive. */
fun interface FileFetcher {
    /** [onProgress] gets a value between 0 and 1 when the size is known. Returns the number of bytes. */
    suspend fun fetch(url: String, target: Path, onProgress: (Float) -> Unit): Long

    /** Whether the server has sound for this address. Reads only the start. Null when the answer proves nothing. */
    suspend fun hasSound(url: String): Boolean? = null
}

/** What the app needs from the system it runs on. */
interface Platform {
    /** What has to stay: downloads, settings, the queue. */
    val dataFolder: Path
    /** What the server can send again. */
    val cacheFolder: Path
    val files: FileSystem get() = FileSystem.SYSTEM
    val transport: HttpTransport
    val fetcher: FileFetcher
    val secrets: SecretStore
    val network: StateFlow<Network>
    val io: CoroutineDispatcher
    /** Shown on other devices that offer to continue the music from here. */
    val deviceName: String
    /** The kinds of files that play without the help of the server. */
    val nativeSuffixes: Set<String>
    /** Phones have a mobile connection, for which there are settings of its own. */
    val isPhone: Boolean
    val version: String

    fun openLink(url: String)
    fun makeEngine(): AudioEngine
}
