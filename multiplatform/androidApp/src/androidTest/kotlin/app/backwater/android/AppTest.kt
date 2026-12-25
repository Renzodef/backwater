package app.backwater.android

import android.content.ComponentName
import android.content.Intent
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import app.backwater.FakeServer
import app.backwater.app.KeystoreFile
import java.io.File
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The app as it is, on a phone, with a small server inside the test. */
@RunWith(AndroidJUnit4::class)
class AppTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val app = context.applicationContext as BackwaterApplication
    private val device = UiDevice.getInstance(instrumentation)

    private fun <Value> onMain(action: () -> Value): Value {
        var value: Value? = null
        instrumentation.runOnMainSync { value = action() }
        @Suppress("UNCHECKED_CAST")
        return value as Value
    }

    private fun until(what: String, seconds: Int = 30, condition: () -> Boolean) {
        val end = System.currentTimeMillis() + seconds * 1000
        while (!onMain(condition)) {
            check(System.currentTimeMillis() < end) { "Did not happen: $what" }
            Thread.sleep(50)
        }
    }

    private fun picture(name: String) {
        device.waitForIdle()
        device.takeScreenshot(File(context.getExternalFilesDir(null), "$name.png"))
    }

    @Test
    fun signsInPlaysAndAnswersTheSystem() {
        val files = instrumentation.context.assets
        FakeServer { name -> files.open(name).use { it.readBytes() } }.use { server ->
            context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
            assertTrue(device.wait(Until.hasObject(By.text("Backwater")), 20_000))
            picture("sign-in")
            var failure: Throwable? = null
            onMain {
                app.scope.launch {
                    try {
                        app.model.signIn("", server.address, "listener", "secret")
                    } catch (error: Exception) {
                        failure = error
                    }
                }
            }
            until("albums") { failure?.let { throw it }; app.model.visibleAlbums.isNotEmpty() && !app.model.isSyncing }
            assertTrue(device.wait(Until.hasObject(By.textContains("Two Halves")), 10_000))
            picture("library")

            val account = File(context.noBackupFilesDir, "account")
            assertTrue(account.isFile)
            assertFalse(account.readBytes().decodeToString().contains("listener"))

            onMain { app.model.play(app.model.visibleAlbums.first()) }
            until("music") { app.model.player.isPlaying && app.model.player.position > 0.2 }
            // The next song goes on by itself, and the queue of the app goes along.
            until("the second song") { app.model.player.currentSong?.id == "s2" }

            // What a headset, a watch or the lock screen sees.
            val controls = MediaController.Builder(context, SessionToken(context, ComponentName(context, PlaybackService::class.java))).buildAsync().get(20, TimeUnit.SECONDS)
            onMain { app.model.play(app.model.visibleAlbums.first()) }
            until("the title") { controls.mediaMetadata.title == "First half" && controls.isPlaying }
            onMain { controls.seekToNext() }
            until("next") { app.model.player.currentSong?.id == "s2" && controls.mediaMetadata.title == "Second half" }
            onMain { controls.pause() }
            until("pause") { !app.model.player.isPlaying && !controls.isPlaying }
            onMain { controls.seekToPrevious() }
            until("previous") { app.model.player.currentSong?.id == "s1" }
            onMain { controls.pause() }
            onMain { app.router.openPlayer() }
            assertTrue(device.wait(Until.hasObject(By.text("First half")), 10_000))
            picture("player")
            onMain { controls.release() }
            assertTrue(server.requests.any { it.startsWith("stream id=s1 ") })
        }
    }

    @Test
    fun theKeystoreKeepsASecret() {
        val file = File(context.noBackupFilesDir, "test-secret")
        val secrets = KeystoreFile(file, "test")
        secrets.write("a token")
        assertEquals("a token", KeystoreFile(file, "test").read())
        assertFalse(file.readBytes().decodeToString().contains("token"))
        file.writeBytes(file.readBytes().also { it[it.lastIndex] = (it.last() + 1).toByte() })
        assertNull(secrets.read())
        secrets.write(null)
        assertFalse(file.exists())
    }
}
