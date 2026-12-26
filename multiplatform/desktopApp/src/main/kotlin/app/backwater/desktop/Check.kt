package app.backwater.desktop

import app.backwater.app.AppModel
import app.backwater.audio.Decoder
import app.backwater.audio.FileInput
import app.backwater.ui.PlayerPanel
import app.backwater.ui.Router
import java.awt.GraphicsEnvironment
import java.awt.Robot
import java.awt.Window
import java.io.File
import javax.imageio.ImageIO
import kotlin.concurrent.thread
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Looks at the packaged app once: does the window have something in it, can it read music, is it known to the system. */
class Check(val folder: File, private val songs: List<File>) {
    var hasFailed = false
        private set
    private val report = StringBuilder()

    private fun step(name: String, action: () -> String) {
        val result = try {
            action()
        } catch (error: Throwable) {
            hasFailed = true
            "FAILED ${error.stackTraceToString()}"
        }
        report.appendLine("$name: $result")
    }

    /** A start that gets stuck says where, and fails, instead of waiting for ever. */
    fun guard() = thread(isDaemon = true, name = "guard") {
        Thread.sleep(60_000)
        System.err.println("STUCK. So far:\n$report")
        for ((thread, lines) in Thread.getAllStackTraces()) System.err.println("\"${thread.name}\" ${thread.state}\n" + lines.joinToString("") { "    at $it\n" })
        System.err.flush()
        Runtime.getRuntime().halt(2)
    }

    suspend fun run(window: Window, model: AppModel, router: Router, hasControls: Boolean, leave: () -> Unit) {
        folder.mkdirs()
        delay(4.seconds)
        step("window") {
            val screen = GraphicsEnvironment.getLocalGraphicsEnvironment().maximumWindowBounds
            check(window.bounds in screen) { "${window.bounds} is not inside $screen" }
            "${window.width} × ${window.height} at ${window.x}, ${window.y}"
        }
        step("library") { picture(window, "library") }
        router.openPlayer()
        router.panel = PlayerPanel.Lyrics
        delay(2.seconds)
        step("player") { picture(window, "player") }
        withContext(Dispatchers.IO) {
            for (song in songs) step(song.name) {
                Decoder(FileInput(song)).use { decoder ->
                    val samples = FloatArray(4096 * 2)
                    var frames = 0
                    while (true) frames += decoder.read(samples, 0, 4096).takeIf { it > 0 } ?: break
                    check(frames > 0) { "There is no sound in it" }
                    "$frames frames at ${decoder.rate} Hz"
                }
            }
        }
        step("media controls") { if (hasControls) "connected" else "none" }
        step("song") { checkNotNull(model.player.currentSong).title }
        File(folder, "report.txt").writeText(report.toString())
        leave()
    }

    private fun picture(window: Window, name: String): String {
        val image = Robot().createScreenCapture(window.bounds)
        ImageIO.write(image, "png", File(folder, "$name.png"))
        val colors = buildSet { for (y in 0 until image.height step 5) for (x in 0 until image.width step 5) add(image.getRGB(x, y)) }.size
        check(colors > 20) { "The window is empty" }
        return "${image.width} × ${image.height}, $colors colors"
    }
}
