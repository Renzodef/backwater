package app.backwater.desktop

import androidx.compose.runtime.snapshotFlow
import app.backwater.app.AppModel
import app.backwater.app.CoverDetail
import app.backwater.core.RepeatMode
import app.backwater.core.Song
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.Job
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** The functions of `windows/MediaControls.cpp`. */
internal object NativeControls {
    fun interface Listener {
        fun request(kind: Int, value: Long)
    }

    @JvmStatic external fun open(window: Long, listener: Listener): Long
    /** Whether Windows took it. */
    @JvmStatic external fun song(player: Long, title: String, artist: String, album: String, cover: ByteArray?): Boolean
    @JvmStatic external fun state(player: Long, status: Int, position: Long, duration: Long, isShuffled: Boolean, repeatMode: Int)
    @JvmStatic external fun close(player: Long)
}

/** The panel of the system that shows the song, or a stand-in for it. Times are in milliseconds. */
internal interface MediaPanel {
    fun song(title: String, artist: String, album: String, cover: ByteArray?)
    fun state(status: Int, position: Long, duration: Long, isShuffled: Boolean, repeatMode: Int)
    fun close()
}

/** The media keys of Windows, and the panel with the song next to its volume control. */
internal class WindowsControls(private val model: AppModel, private val scope: CoroutineScope, private val thread: ExecutorCoroutineDispatcher) : AutoCloseable {
    private var panel: MediaPanel? = null
    private var watch: Job? = null

    fun show(panel: MediaPanel) {
        this.panel = panel
        watch = scope.launch {
            launch { snapshotFlow { model.player.currentSong }.collectLatest { showSong(it) } }
            launch {
                snapshotFlow { listOf(model.player.currentSong?.id, model.player.isPlaying, model.player.duration, model.player.queue.isShuffled, model.player.queue.repeatMode) }.collectLatest {
                    showState()
                    // Windows counts by itself, but wants to be put right now and then.
                    while (model.player.isPlaying) {
                        delay(5.seconds)
                        showState()
                    }
                }
            }
            model.player.onJumps { showState() }
        }
    }

    private suspend fun showSong(song: Song?) = coroutineScope {
        suspend fun send(cover: ByteArray?) = withContext(thread) { panel?.song(song?.title.orEmpty(), song?.artist.orEmpty(), song?.album.orEmpty(), cover) }
        val picture = async { song?.coverArt?.let { model.covers.file(it, CoverDetail.Medium) }?.let { read(File(it.toString())) } }
        // Usually it is on the device already. The name of the song does not wait for the network.
        val soon = withTimeoutOrNull(250.milliseconds) { picture.await() }
        send(soon)
        if (soon == null) picture.await()?.let { send(it) }
    }

    private suspend fun read(file: File): ByteArray? = withContext(Dispatchers.IO) {
        try {
            file.readBytes()
        } catch (_: IOException) {
            null
        }
    }

    private suspend fun showState() {
        val player = model.player
        val status = if (player.currentSong == null) CLOSED else if (player.isPlaying) PLAYING else PAUSED
        val position = millis(player.position)
        val duration = millis(player.duration)
        val isShuffled = player.queue.isShuffled
        val repeatMode = REPEAT.indexOf(player.queue.repeatMode)
        withContext(thread) { panel?.state(status, position.coerceAtMost(duration), duration, isShuffled, repeatMode) }
    }

    /** Arrives on a thread of Windows, the player belongs to the main thread. */
    fun request(kind: Int, value: Long) {
        scope.launch {
            val player = model.player
            when (kind) {
                PLAY -> player.resume()
                PAUSE, STOP -> player.pause()
                NEXT -> player.next()
                PREVIOUS -> player.previous()
                SEEK -> player.seek(value / 1000.0)
                SHUFFLE -> player.setShuffled(value != 0L)
                REPEAT_MODE -> REPEAT.getOrNull(value.toInt())?.let(player::setRepeat)
            }
        }
    }

    private fun millis(seconds: Double) = (seconds * 1000).toLong().coerceAtLeast(0)

    override fun close() {
        watch?.cancel()
        runBlocking { withTimeoutOrNull(2.seconds) { withContext(thread) { panel?.close() } } }
        thread.close()
    }

    companion object {
        const val PLAY = 0
        const val PAUSE = 1
        const val STOP = 2
        const val NEXT = 6
        const val PREVIOUS = 7
        const val SEEK = 100
        const val SHUFFLE = 101
        const val REPEAT_MODE = 102

        const val CLOSED = 0
        const val PLAYING = 3
        const val PAUSED = 4

        /** In the order of Windows. */
        val REPEAT = listOf(RepeatMode.Off, RepeatMode.One, RepeatMode.All)

        /** One thread for everything that Windows is told. */
        fun thread(): ExecutorCoroutineDispatcher = Executors.newSingleThreadExecutor { Thread(it, "media controls").apply { isDaemon = true } }.asCoroutineDispatcher()

        /** Null when the library is not there, as in an app that was built without the C++ tools. The app works without it. */
        suspend fun connect(model: AppModel, scope: CoroutineScope, window: Long): WindowsControls? {
            val library = System.getProperty("compose.application.resources.dir")?.let { File(it, "backwater-media.dll") }
            if (library?.isFile != true) return missing("the library is not in the app")
            val thread = thread()
            val controls = WindowsControls(model, scope, thread)
            val panel = try {
                withContext(thread) {
                    @Suppress("UnsafeDynamicallyLoadedCode")
                    System.load(library.path)
                    val player = NativeControls.open(window, controls::request)
                    object : MediaPanel {
                        override fun song(title: String, artist: String, album: String, cover: ByteArray?) {
                            NativeControls.song(player, title, artist, album, cover)
                        }
                        override fun state(status: Int, position: Long, duration: Long, isShuffled: Boolean, repeatMode: Int) =
                            NativeControls.state(player, status, position, duration, isShuffled, repeatMode)
                        override fun close() = NativeControls.close(player)
                    }
                }
            } catch (error: UnsatisfiedLinkError) {
                thread.close()
                return missing(error.toString())
            } catch (error: IllegalStateException) {
                thread.close()
                return missing(error.toString())
            }
            controls.show(panel)
            return controls
        }

        private fun missing(reason: String): WindowsControls? {
            System.err.println("The media keys are not available: $reason")
            return null
        }
    }
}
