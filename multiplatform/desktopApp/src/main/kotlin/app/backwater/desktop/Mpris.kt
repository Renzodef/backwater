package app.backwater.desktop

import androidx.compose.runtime.snapshotFlow
import app.backwater.app.AppModel
import app.backwater.app.CoverDetail
import app.backwater.core.PlayQueue
import app.backwater.core.RepeatMode
import java.io.File
import kotlin.math.abs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.freedesktop.dbus.DBusPath
import org.freedesktop.dbus.annotations.DBusInterfaceName
import org.freedesktop.dbus.connections.impl.DBusConnection
import org.freedesktop.dbus.connections.impl.DBusConnectionBuilder
import org.freedesktop.dbus.exceptions.DBusException
import org.freedesktop.dbus.interfaces.DBusInterface
import org.freedesktop.dbus.interfaces.Properties
import org.freedesktop.dbus.messages.DBusSignal
import org.freedesktop.dbus.types.DBusMapType
import org.freedesktop.dbus.types.Variant

@Suppress("FunctionName")
@DBusInterfaceName(Mpris.APP)
interface MediaPlayer2 : DBusInterface {
    fun Raise()
    fun Quit()
}

@Suppress("FunctionName")
@DBusInterfaceName(Mpris.PLAYER)
interface MediaPlayer2Player : DBusInterface {
    fun Next()
    fun Previous()
    fun Pause()
    fun PlayPause()
    fun Stop()
    fun Play()
    fun Seek(offset: Long)
    fun SetPosition(track: DBusPath, position: Long)
    fun OpenUri(address: String)

    class Seeked(path: String, val position: Long) : DBusSignal(path, position)
}

/**
 * The media keys and the player of a Linux desktop, over D-Bus (the MPRIS standard).
 * Calls arrive on a thread of D-Bus, the player belongs to the main thread.
 */
class Mpris private constructor(
    private val connection: DBusConnection, private val model: AppModel, private val scope: CoroutineScope,
    private val onShow: () -> Unit, private val onQuit: () -> Unit,
) : MediaPlayer2, MediaPlayer2Player, Properties, AutoCloseable {
    private var watch: Job? = null
    private var cover: String? = null

    private fun watch() {
        watch = scope.launch {
            launch {
                snapshotFlow { Triple(model.player.queue, model.player.isPlaying, model.player.duration) }.collectLatest { (queue) ->
                    val picture = queue.current?.song?.coverArt?.let { model.covers.file(it, CoverDetail.Medium) }
                    cover = picture?.let { File(it.toString()).toURI().toString().replaceFirst("file:/", "file:///") }
                    val values = player().filterKeys { it != "Position" }
                    withContext(Dispatchers.IO) { send(Properties.PropertiesChanged(PATH, PLAYER, values, emptyList<String>())) }
                }
            }
            // The desktop counts by itself. It only needs to know about jumps.
            var last = model.player.position
            var lastTime = System.nanoTime()
            snapshotFlow { model.player.position }.collect { position ->
                val now = System.nanoTime()
                val expected = last + if (model.player.isPlaying) (now - lastTime) / 1e9 else 0.0
                last = position
                lastTime = now
                if (abs(position - expected) > 1.5) withContext(Dispatchers.IO) { send(MediaPlayer2Player.Seeked(PATH, micros(position))) }
            }
        }
    }

    private fun send(signal: DBusSignal) {
        if (connection.isConnected) connection.sendMessage(signal)
    }

    private fun act(action: () -> Unit) {
        scope.launch { action() }
    }

    override fun getObjectPath() = PATH
    override fun isRemote() = false

    override fun Raise() = onShow()
    override fun Quit() = act(onQuit)
    override fun Next() = act(model.player::next)
    override fun Previous() = act(model.player::previous)
    override fun Pause() = act(model.player::pause)
    override fun PlayPause() = act(model.player::toggle)
    override fun Stop() = act(model.player::pause)
    override fun Play() = act(model.player::resume)
    override fun Seek(offset: Long) = act {
        val target = model.player.position + offset / 1e6
        if (target >= model.player.duration) model.player.next() else model.player.seek(target.coerceAtLeast(0.0))
    }

    override fun SetPosition(track: DBusPath, position: Long) = act {
        // The song may have changed since the desktop asked.
        if (track.path == trackPath(model.player.queue)) model.player.seek(position / 1e6)
    }

    override fun OpenUri(address: String) = Unit

    override fun <Value> Get(interfaceName: String, name: String): Value {
        val value = GetAll(interfaceName)[name] ?: throw IllegalArgumentException("There is no $name")
        @Suppress("UNCHECKED_CAST")
        return value as Value
    }

    override fun <Value> Set(interfaceName: String, name: String, value: Value) = act {
        val content = (value as? Variant<*>)?.value ?: value
        when (name) {
            "Shuffle" -> model.player.setShuffled(content == true)
            "LoopStatus" -> model.player.setRepeat(when (content) { "Track" -> RepeatMode.One; "Playlist" -> RepeatMode.All; else -> RepeatMode.Off })
        }
    }

    override fun GetAll(interfaceName: String): Map<String, Variant<*>> = runBlocking {
        withContext(scope.coroutineContext.minusKey(Job)) { if (interfaceName == APP) app() else player() }
    }

    private fun app(): Map<String, Variant<*>> = mapOf(
        "CanQuit" to Variant(true), "CanRaise" to Variant(true), "HasTrackList" to Variant(false), "Identity" to Variant("Backwater"),
        // The name of the menu entry in the package, which is where the desktop takes the icon from.
        "DesktopEntry" to Variant("backwater"),
        "SupportedUriSchemes" to Variant(emptyArray<String>()), "SupportedMimeTypes" to Variant(emptyArray<String>()),
    )

    private fun player(): Map<String, Variant<*>> {
        val player = model.player
        val song = player.currentSong
        val metadata = buildMap<String, Variant<*>> {
            put("mpris:trackid", Variant(DBusPath(trackPath(player.queue))))
            if (song == null) return@buildMap
            put("mpris:length", Variant(micros(player.duration)))
            cover?.let { put("mpris:artUrl", Variant(it)) }
            put("xesam:title", Variant(song.title))
            song.album?.let { put("xesam:album", Variant(it)) }
            song.artist?.let { put("xesam:artist", Variant(arrayOf(it))) }
        }
        return mapOf(
            "PlaybackStatus" to Variant(if (song == null) "Stopped" else if (player.isPlaying) "Playing" else "Paused"),
            "LoopStatus" to Variant(when (player.queue.repeatMode) { RepeatMode.Off -> "None"; RepeatMode.One -> "Track"; RepeatMode.All -> "Playlist" }),
            "Shuffle" to Variant(player.queue.isShuffled),
            "Rate" to Variant(1.0), "MinimumRate" to Variant(1.0), "MaximumRate" to Variant(1.0), "Volume" to Variant(1.0),
            "Metadata" to Variant(metadata, DBusMapType(String::class.java, Variant::class.java)),
            "Position" to Variant(micros(player.position)),
            "CanGoNext" to Variant(song != null), "CanGoPrevious" to Variant(song != null), "CanPlay" to Variant(song != null),
            "CanPause" to Variant(song != null), "CanSeek" to Variant(song != null && player.duration > 0), "CanControl" to Variant(true),
        )
    }

    private fun micros(seconds: Double) = (seconds * 1e6).toLong()

    /** A path may only have letters and numbers in it. */
    private fun trackPath(queue: PlayQueue): String =
        queue.current?.let { "/app/backwater/track/" + it.id.map { letter -> if (letter in 'a'..'z' || letter in 'A'..'Z' || letter in '0'..'9') letter else '_' }.joinToString("") }
            ?: "/org/mpris/MediaPlayer2/TrackList/NoTrack"

    override fun close() {
        watch?.cancel()
        connection.close()
    }

    companion object {
        const val APP = "org.mpris.MediaPlayer2"
        const val PLAYER = "org.mpris.MediaPlayer2.Player"
        const val PATH = "/org/mpris/MediaPlayer2"
        const val NAME = "org.mpris.MediaPlayer2.backwater"

        /** Null when the system has no D-Bus. The app works without it. */
        fun connect(model: AppModel, scope: CoroutineScope, onShow: () -> Unit, address: String? = null, onQuit: () -> Unit): Mpris? = try {
            val builder = if (address == null) DBusConnectionBuilder.forSessionBus() else DBusConnectionBuilder.forAddress(address)
            val connection = builder.withShared(false).build()
            Mpris(connection, model, scope, onShow, onQuit).also {
                connection.exportObject(PATH, it)
                connection.requestBusName(NAME)
                it.watch()
            }
        } catch (error: DBusException) {
            missing(error)
        } catch (error: RuntimeException) {
            missing(error)
        }

        private fun missing(error: Exception): Mpris? {
            System.err.println("The media keys are not available: $error, ${error.cause}")
            return null
        }
    }
}
