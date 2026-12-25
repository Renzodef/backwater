package app.backwater.app

import app.backwater.audio.AudioEngine
import app.backwater.audio.DesktopAudioEngine
import app.backwater.audio.FileInput
import app.backwater.audio.LineOutput
import app.backwater.audio.PcmOutput
import app.backwater.audio.StreamInput
import app.backwater.core.HttpTransport
import java.awt.Desktop
import java.io.File
import java.io.IOException
import java.net.NetworkInterface
import java.net.URI
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.AclEntry
import java.nio.file.attribute.AclEntryPermission
import java.nio.file.attribute.AclEntryType
import java.nio.file.attribute.AclFileAttributeView
import java.nio.file.attribute.PosixFilePermissions
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import okio.Path
import okio.Path.Companion.toOkioPath

enum class DesktopSystem(val label: String) {
    Windows("Windows"), Linux("Linux"), Mac("Mac");

    companion object {
        val current: DesktopSystem = System.getProperty("os.name").lowercase().let { if (it.startsWith("windows")) Windows else if (it.startsWith("mac")) Mac else Linux }
    }
}

/** A file in the user's own folder that no other user of the computer can open. */
class PrivateFile(private val file: File) : SecretStore {
    override fun read(): String? = try {
        file.takeIf { it.isFile }?.readText()
    } catch (_: IOException) {
        null
    }

    override fun write(secret: String?) {
        if (secret == null) {
            file.delete()
            return
        }
        val folder = file.absoluteFile.parentFile
        folder.mkdirs()
        val isPosix = "posix" in folder.toPath().fileSystem.supportedFileAttributeViews()
        // The rights are there before the content, so there is no moment in which others could read it.
        val fresh = if (isPosix) {
            Files.createTempFile(folder.toPath(), "account", ".new", PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rw-------")))
        } else {
            Files.createTempFile(folder.toPath(), "account", ".new").also { path ->
                val rights = Files.getFileAttributeView(path, AclFileAttributeView::class.java) ?: return@also
                rights.acl = listOf(AclEntry.newBuilder().setType(AclEntryType.ALLOW).setPrincipal(rights.owner).setPermissions(*AclEntryPermission.entries.toTypedArray()).build())
            }
        }
        Files.write(fresh, secret.toByteArray())
        Files.move(fresh, file.toPath(), StandardCopyOption.REPLACE_EXISTING)
    }
}

/** Windows, Linux, and a Mac while the app is being made. */
class DesktopPlatform(
    override val version: String,
    private val scope: CoroutineScope,
    data: File = defaultData,
    cache: File = defaultCache,
    private val openOutput: (Int) -> PcmOutput = LineOutput::open,
) : Platform {
    private val client = httpClient(version).trustingTheSystem()
    private val streams = File(cache, "streams")

    override val dataFolder: Path = data.toOkioPath()
    override val cacheFolder: Path = cache.toOkioPath()
    override val transport: HttpTransport = OkHttpTransport(client)
    override val fetcher: FileFetcher = OkHttpFetcher(client)
    override val secrets: SecretStore = PrivateFile(File(data, "account.json"))
    override val io: CoroutineDispatcher = Dispatchers.IO
    override val deviceName: String = DesktopSystem.current.label
    override val isPhone = false
    /** FFmpeg reads all of these. */
    override val nativeSuffixes = setOf(
        "mp3", "m4a", "m4b", "aac", "flac", "wav", "mp4", "ogg", "oga", "opus", "alac", "aif", "aiff", "aifc", "wma", "ape", "wv", "tta", "mpc", "mka", "webm", "dsf", "dff",
    )

    private val connection = MutableStateFlow(Network(name = addresses()))
    override val network: StateFlow<Network> get() = connection

    init {
        // What an earlier run could not take away.
        streams.listFiles()?.forEach { it.delete() }
        scope.launch(io) {
            while (true) {
                delay(5.seconds)
                val name = addresses()
                connection.value = Network(isConnected = name.isNotEmpty(), name = name)
            }
        }
    }

    /** Java does not tell when the network changes, but the addresses of the computer do. */
    private fun addresses(): String = try {
        NetworkInterface.networkInterfaces().filter { it.isUp && !it.isLoopback }.toList()
            .flatMap { card -> card.interfaceAddresses.mapNotNull { it.address }.filter { !it.isLinkLocalAddress }.map { it.hostAddress } }.sorted().joinToString()
    } catch (_: IOException) {
        ""
    }

    override fun openLink(url: String) {
        scope.launch(io) {
            try {
                if (Desktop.isDesktopSupported() && Desktop.getDesktop().isSupported(Desktop.Action.BROWSE)) Desktop.getDesktop().browse(URI(url))
                else if (DesktopSystem.current == DesktopSystem.Linux) ProcessBuilder("xdg-open", url).start()
            } catch (_: IOException) {
                // There is no browser. The address is on the screen.
            }
        }
    }

    override fun makeEngine(): AudioEngine = DesktopAudioEngine(
        openInput = { track -> track.file?.let { FileInput(File(it)) } ?: StreamInput(client, track.url.orEmpty(), streams) },
        openOutput = openOutput,
        post = { action -> scope.launch { action() } },
    )

    companion object {
        private val home = File(System.getProperty("user.home"))

        private fun folder(variable: String, fallback: String): File = System.getenv(variable)?.takeIf { it.isNotBlank() }?.let(::File) ?: File(home, fallback)

        val defaultData: File = when (DesktopSystem.current) {
            DesktopSystem.Windows -> File(folder("LOCALAPPDATA", "AppData/Local"), "Backwater/Data")
            DesktopSystem.Mac -> File(home, "Library/Application Support/Backwater Desktop")
            DesktopSystem.Linux -> File(folder("XDG_DATA_HOME", ".local/share"), "backwater")
        }

        val defaultCache: File = when (DesktopSystem.current) {
            DesktopSystem.Windows -> File(folder("LOCALAPPDATA", "AppData/Local"), "Backwater/Cache")
            DesktopSystem.Mac -> File(home, "Library/Caches/Backwater Desktop")
            DesktopSystem.Linux -> File(folder("XDG_CACHE_HOME", ".cache"), "backwater")
        }
    }
}
