package app.backwater.desktop

import androidx.compose.runtime.snapshots.Snapshot
import app.backwater.app.AppModel
import app.backwater.app.DemoLibrary
import app.backwater.app.DesktopPlatform
import app.backwater.app.DesktopSystem
import app.backwater.app.Platform
import app.backwater.audio.AudioEngine
import app.backwater.audio.SilentEngine
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.freedesktop.dbus.bin.EmbeddedDBusDaemon
import org.freedesktop.dbus.connections.impl.DBusConnectionBuilder
import org.freedesktop.dbus.interfaces.Properties

/** Talks to the app the way a Linux desktop does, over a bus that only exists in this test. */
class MprisTest {
    private class TestPlatform(base: Platform, private val scope: CoroutineScope) : Platform by base {
        override fun makeEngine(): AudioEngine = SilentEngine(scope)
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
    fun theDesktopControlsThePlayer() {
        // Windows has no D-Bus.
        if (DesktopSystem.current == DesktopSystem.Windows) return
        val folder = Files.createTempDirectory("mpris").toFile()
        val address = "unix:path=$folder/bus"
        val main = Dispatchers.Default.limitedParallelism(1)
        val scope = CoroutineScope(SupervisorJob() + main)
        var shown = 0
        try {
            EmbeddedDBusDaemon("$address,listen=true").use { daemon ->
                daemon.startInBackgroundAndWait()
                val model = runBlocking(main) {
                    AppModel(TestPlatform(DesktopPlatform("1.0.0", scope, folder.resolve("data"), folder.resolve("cache")), scope), scope, isDemo = true).also(DemoLibrary::fill)
                }
                val controls = assertNotNull(Mpris.connect(model, scope, { shown++ }, address) {})
                DBusConnectionBuilder.forAddress(address).withShared(false).build().use { desktop ->
                    val changes = CopyOnWriteArrayList<Map<String, Any?>>()
                    desktop.addSigHandler(Properties.PropertiesChanged::class.java) { signal -> changes += signal.propertiesChanged.mapValues { it.value.value } }
                    val app = desktop.getRemoteObject(Mpris.NAME, Mpris.PATH, MediaPlayer2::class.java)
                    val player = desktop.getRemoteObject(Mpris.NAME, Mpris.PATH, MediaPlayer2Player::class.java)
                    val properties = desktop.getRemoteObject(Mpris.NAME, Mpris.PATH, Properties::class.java)
                    fun read(name: String) = properties.GetAll(Mpris.PLAYER).getValue(name).value
                    fun title() = (read("Metadata") as Map<*, *>)["xesam:title"].let { (it as org.freedesktop.dbus.types.Variant<*>).value }

                    app.Raise()
                    until("window") { shown == 1 }
                    assertEquals("Backwater", properties.Get<Any>(Mpris.APP, "Identity").let { (it as? org.freedesktop.dbus.types.Variant<*>)?.value ?: it })
                    val songs = runBlocking { withContext(main) { model.player.queue.items.map { it.song.title } } }
                    val first = runBlocking { withContext(main) { model.player.queue.currentIndex!! } }
                    assertEquals(songs[first], title())

                    changes.clear()
                    player.Next()
                    until("next") { title() == songs[first + 1] }
                    until("signal") { changes.any { it["PlaybackStatus"] != null && "Metadata" in it } }
                    player.Pause()
                    until("pause") { read("PlaybackStatus") == "Paused" }
                    player.PlayPause()
                    until("play") { read("PlaybackStatus") == "Playing" }
                    player.Seek(30_000_000)
                    until("seek") { read("Position") as Long >= 30_000_000 }
                    assertTrue(read("CanGoNext") as Boolean)
                }
                controls.close()
            }
        } finally {
            scope.cancel()
            folder.deleteRecursively()
        }
    }

    @Test
    fun aSecondAppShowsTheFirst() {
        val folder = Files.createTempDirectory("instance").toFile()
        try {
            var shown = 0
            val file = folder.resolve("running")
            val first = assertNotNull(SingleInstance.take(file) { shown++ })
            assertEquals(null, SingleInstance.take(file) {})
            until("first window") { shown == 1 }
            first.close()
            // Also after an app that could not clean up.
            file.writeText("")
            assertNotNull(SingleInstance.take(file) {}).close()
        } finally {
            folder.deleteRecursively()
        }
    }
}
