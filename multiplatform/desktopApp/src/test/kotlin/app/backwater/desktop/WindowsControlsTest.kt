package app.backwater.desktop

import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.awt.ComposeWindow
import app.backwater.app.AppModel
import app.backwater.app.DemoLibrary
import app.backwater.app.DesktopPlatform
import app.backwater.app.DesktopSystem
import app.backwater.app.Platform
import app.backwater.audio.AudioEngine
import app.backwater.audio.SilentEngine
import app.backwater.core.RepeatMode
import java.awt.Color
import java.awt.image.BufferedImage
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import javax.imageio.ImageIO
import javax.swing.SwingUtilities
import kotlin.test.Test
import kotlin.test.assertContains
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext

class WindowsControlsTest {
    private class TestPlatform(base: Platform, private val scope: CoroutineScope) : Platform by base {
        override fun makeEngine(): AudioEngine = SilentEngine(scope)
    }

    private data class State(val status: Int, val position: Long, val duration: Long, val isShuffled: Boolean, val repeatMode: Int)

    /** Remembers what Windows would show. */
    private class TestPanel : MediaPanel {
        @Volatile var title = ""
        @Volatile var artist = ""
        @Volatile var state: State? = null
        @Volatile var isClosed = false

        override fun song(title: String, artist: String, album: String, cover: ByteArray?) {
            this.title = title
            this.artist = artist
        }

        override fun state(status: Int, position: Long, duration: Long, isShuffled: Boolean, repeatMode: Int) {
            state = State(status, position, duration, isShuffled, repeatMode)
        }

        override fun close() {
            isClosed = true
        }
    }

    private fun until(what: String, condition: () -> Boolean) {
        val end = System.currentTimeMillis() + 10_000
        while (!condition()) {
            check(System.currentTimeMillis() < end) { "Did not happen: $what" }
            // In the app the screens do this.
            Snapshot.sendApplyNotifications()
            Thread.sleep(20)
        }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun windowsControlsThePlayer() {
        val folder = Files.createTempDirectory("controls").toFile()
        val main = Dispatchers.Default.limitedParallelism(1)
        val scope = CoroutineScope(SupervisorJob() + main)
        try {
            val model = runBlocking(main) {
                AppModel(TestPlatform(DesktopPlatform("1.0.0", scope, folder.resolve("data"), folder.resolve("cache")), scope), scope, isDemo = true).also(DemoLibrary::fill)
            }
            val panel = TestPanel()
            val controls = WindowsControls(model, scope, WindowsControls.thread())
            controls.show(panel)
            val songs = runBlocking { withContext(main) { model.player.queue.items.map { it.song } } }
            val first = runBlocking { withContext(main) { model.player.queue.currentIndex!! } }
            until("song") { panel.title == songs[first].title && panel.artist == songs[first].artist }

            controls.request(WindowsControls.NEXT, 0)
            until("next") { panel.title == songs[first + 1].title }
            controls.request(WindowsControls.PREVIOUS, 0)
            until("previous") { panel.title == songs[first].title }
            controls.request(WindowsControls.PAUSE, 0)
            until("pause") { panel.state?.status == WindowsControls.PAUSED }
            controls.request(WindowsControls.PLAY, 0)
            until("play") { panel.state?.status == WindowsControls.PLAYING }
            controls.request(WindowsControls.SEEK, 30_000)
            until("seek") { panel.state!!.position >= 30_000 && panel.state!!.duration > 30_000 }
            controls.request(WindowsControls.REPEAT_MODE, 2)
            until("repeat") { panel.state?.repeatMode == WindowsControls.REPEAT.indexOf(RepeatMode.All) }
            controls.request(WindowsControls.SHUFFLE, 1)
            until("shuffle") { panel.state?.isShuffled == true }
            // Something that a later Windows could send.
            controls.request(55, 0)

            controls.close()
            assertTrue(panel.isClosed)
        } finally {
            scope.cancel()
            folder.deleteRecursively()
        }
    }

    /** Shows a song with a cover and asks Windows for it, as its own panel does. */
    @Test
    fun windowsShowsTheSong() {
        val library = System.getProperty("backwater.media")?.let(::File)?.takeIf(File::exists) ?: return
        check(DesktopSystem.current == DesktopSystem.Windows)
        var window: ComposeWindow? = null
        var handle = 0L
        SwingUtilities.invokeAndWait {
            window = ComposeWindow().apply {
                setSize(400, 600)
                isVisible = true
            }
            handle = window!!.windowHandle
        }
        try {
            @Suppress("UnsafeDynamicallyLoadedCode")
            System.load(library.path)
            val player = NativeControls.open(handle) { _, _ -> }
            val picture = BufferedImage(300, 300, BufferedImage.TYPE_INT_RGB).apply { createGraphics().apply { color = Color.ORANGE; fillRect(0, 0, 300, 300) }.dispose() }
            val cover = ByteArrayOutputStream().also { ImageIO.write(picture, "png", it) }.toByteArray()
            assertTrue(NativeControls.song(player, "Città di sale", "Marea Bassa", "Il sale sulle mani", cover))
            NativeControls.state(player, WindowsControls.PLAYING, 12_000, 200_000, false, 0)

            val look = ProcessBuilder("powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", File(System.getProperty("backwater.tools"), "try-media-keys.ps1").path, "-Look")
                .redirectErrorStream(true).start()
            val answer = look.inputStream.bufferedReader(Charsets.UTF_8).readText()
            assertEquals(0, look.waitFor(), answer)
            println(answer)
            assertContains(answer, Regex("Città di sale \\| Marea Bassa \\| Il sale sulle mani \\| Playing \\| cover [1-9]\\d* bytes \\| 200 s"))
            NativeControls.close(player)
        } finally {
            SwingUtilities.invokeAndWait { window?.dispose() }
        }
    }
}
