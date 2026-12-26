package app.backwater.desktop

import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.toComposeImageBitmap
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.WindowPosition
import androidx.compose.ui.window.application
import androidx.compose.ui.window.rememberWindowState
import app.backwater.app.AppModel
import app.backwater.app.DemoLibrary
import app.backwater.app.DesktopPlatform
import app.backwater.app.DesktopSystem
import app.backwater.app.Platform
import app.backwater.audio.AudioEngine
import app.backwater.audio.SilentEngine
import app.backwater.ui.BackwaterApp
import app.backwater.ui.Router
import app.backwater.ui.shortcut
import java.awt.Dimension
import java.awt.Frame
import java.awt.GraphicsEnvironment
import java.awt.event.WindowEvent
import java.awt.event.WindowFocusListener
import java.io.File
import java.io.IOException
import java.util.Properties
import javax.imageio.ImageIO
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val version: String = Properties().apply { resource("app.properties").use(::load) }.getProperty("version")

private fun resource(name: String) = checkNotNull(DesktopPlatform::class.java.classLoader.getResourceAsStream(name)) { "$name is missing" }

private class DemoPlatform(base: Platform, private val scope: CoroutineScope) : Platform by base {
    override fun makeEngine(): AudioEngine = SilentEngine(scope)
}

/**
 * `--demo` shows an invented library, without a server and without sound.
 * `--check <folder> <songs…>` does the same, writes down what works, and leaves. The builds use it.
 */
fun main(arguments: Array<String>) {
    val check = if (arguments.firstOrNull() == "--check") Check(File(arguments[1]), arguments.drop(2).map(::File)) else null
    check?.guard()
    val isDemo = check != null || "--demo" in arguments
    val cache = check?.folder?.resolve("cache") ?: DesktopPlatform.defaultCache
    val data = check?.folder?.resolve("data") ?: DesktopPlatform.defaultData
    // Where JavaCPP puts the libraries of FFmpeg. Without this they go to a folder of their own in the user's home.
    System.setProperty("org.bytedeco.javacpp.cachedir", File(cache, "libraries").path)

    var show: () -> Unit = {}
    val instance = if (isDemo) null else SingleInstance.take(File(cache, "running")) { show() } ?: return

    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    val platform = DesktopPlatform(version, scope, data, cache)
    val model = AppModel(if (isDemo) DemoPlatform(platform, scope) else platform, scope, isDemo)
    val router = Router(model)
    val size = WindowSize(File(data, "window"))
    if (isDemo) DemoLibrary.fill(model) else scope.launch { model.start() }
    var controls: AutoCloseable? = null

    application(exitProcessOnExit = false) {
        val state = remember { size.read() }.let { rememberWindowState(size = it, position = remember { size.place(it) }) }
        var isLeaving by remember { mutableStateOf(false) }
        Window(
            onCloseRequest = {
                if (!isLeaving) {
                    isLeaving = true
                    scope.launch {
                        // Keeps the queue and the place in the song.
                        if (!isDemo) model.player.pause()
                        size.write(state.size)
                        delay(300)
                        exitApplication()
                    }
                }
            },
            state = state,
            visible = !isLeaving,
            title = "Backwater",
            icon = remember { BitmapPainter(resource("icon.png").use(ImageIO::read).toComposeImageBitmap()) },
            onPreviewKeyEvent = { shortcut(it, model, router) },
        ) {
            LaunchedEffect(Unit) {
                window.minimumSize = Dimension(380, 560)
                show = {
                    scope.launch {
                        window.extendedState = window.extendedState and Frame.ICONIFIED.inv()
                        window.toFront()
                        window.requestFocus()
                    }
                }
                window.addWindowFocusListener(object : WindowFocusListener {
                    override fun windowGainedFocus(event: WindowEvent) = model.setInUse(true)
                    override fun windowLostFocus(event: WindowEvent) = model.setInUse(false)
                })
                controls = when (DesktopSystem.current) {
                    DesktopSystem.Linux -> withContext(Dispatchers.IO) { Mpris.connect(model, scope, show) { window.dispatchEvent(WindowEvent(window, WindowEvent.WINDOW_CLOSING)) } }
                    DesktopSystem.Windows -> WindowsControls.connect(model, scope, window.windowHandle)
                    DesktopSystem.Mac -> null
                }
                check?.run(window, model, router, controls != null, ::exitApplication)
            }
            BackwaterApp(model, router)
        }
    }

    controls?.close()
    instance?.close()
    // The sound engine and the network have threads of their own.
    kotlin.system.exitProcess(if (check?.hasFailed == true) 1 else 0)
}

/** How large the window was the last time. */
private class WindowSize(private val file: File) {
    /** Without the bar of the system. */
    private val screen = GraphicsEnvironment.getLocalGraphicsEnvironment().maximumWindowBounds

    fun read(): DpSize {
        val (width, height) = runCatching { file.readText().trim().split(' ').map(String::toInt) }.getOrNull()?.takeIf { it.size == 2 } ?: listOf(1120, 780)
        return DpSize(width.coerceAtMost(screen.width).coerceAtLeast(380).dp, height.coerceAtMost(screen.height).coerceAtLeast(560).dp)
    }

    /**
     * Systems move each new window a little to the right and down. One that nearly fills the screen would end behind the
     * bar of the system, so it goes to the middle.
     */
    fun place(size: DpSize): WindowPosition {
        val right = screen.width - size.width.value
        val below = screen.height - size.height.value
        if (right >= ROOM && below >= ROOM) return WindowPosition.PlatformDefault
        return WindowPosition((screen.x + right.coerceAtLeast(0f) / 2).dp, (screen.y + below.coerceAtLeast(0f) / 2).dp)
    }

    fun write(size: DpSize) {
        try {
            file.parentFile.mkdirs()
            file.writeText("${size.width.value.toInt()} ${size.height.value.toInt()}")
        } catch (_: IOException) {
            // Then it opens as large as at first.
        }
    }

    private companion object {
        const val ROOM = 200
    }
}
