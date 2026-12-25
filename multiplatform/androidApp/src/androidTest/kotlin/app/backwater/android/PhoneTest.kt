package app.backwater.android

import android.content.Intent
import android.os.ParcelFileDescriptor
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import app.backwater.FakeServer
import app.backwater.app.Phase
import java.io.File
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import kotlin.concurrent.thread
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertTrue

/** The app on a phone, and a small server inside the test. */
abstract class PhoneTest {
    protected val instrumentation = InstrumentationRegistry.getInstrumentation()
    protected val context = instrumentation.targetContext
    protected val app = context.applicationContext as BackwaterApplication
    protected val device: UiDevice = UiDevice.getInstance(instrumentation)

    protected fun <Value> onMain(action: () -> Value): Value {
        var value: Value? = null
        instrumentation.runOnMainSync { value = action() }
        @Suppress("UNCHECKED_CAST")
        return value as Value
    }

    /** Runs something that takes a while on the main thread, which stays free for others. */
    protected fun <Value> wait(seconds: Int = 30, action: suspend () -> Value): Value {
        val answer = CompletableDeferred<Value>()
        app.scope.launch {
            try {
                answer.complete(action())
            } catch (error: Throwable) {
                answer.completeExceptionally(error)
            }
        }
        return runBlocking { withTimeout(seconds * 1000L) { answer.await() } }
    }

    protected fun until(what: String, seconds: Int = 30, condition: () -> Boolean) {
        val end = System.currentTimeMillis() + seconds * 1000
        while (!onMain(condition)) {
            check(System.currentTimeMillis() < end) { "Did not happen: $what" }
            Thread.sleep(50)
        }
    }

    protected fun picture(name: String) {
        device.waitForIdle()
        device.takeScreenshot(File(context.getExternalFilesDir(null), "$name.png"))
    }

    /** What a command prints. A command that never ends does not end the tests either. */
    protected fun shell(command: String): String {
        val output = ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command))
        var text = ""
        val reader = thread { text = output.bufferedReader().readText() }
        reader.join(TimeUnit.SECONDS.toMillis(20))
        if (reader.isAlive) throw TimeoutException(command)
        return text
    }

    protected fun openTheApp() {
        // The list of notifications would lie over it.
        shell("cmd statusbar collapse")
        context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
        assertTrue(device.wait(Until.hasObject(By.pkg(context.packageName).depth(0)), 20_000))
        until("the screen") { app.isVisible }
    }

    protected fun newServer(): FakeServer {
        val files = instrumentation.context.assets
        return FakeServer { name -> files.open(name).use { it.readBytes() } }
    }

    /** The app is on the screen, with the two songs of the server in its library. */
    protected fun signedIn(test: (FakeServer) -> Unit) = newServer().use { server ->
        openTheApp()
        signIn(server)
        try {
            test(server)
        } finally {
            wait { app.model.signOut() }
        }
    }

    /** Another test may have left its account. */
    protected fun signOut() {
        until("the start") { app.model.phase != Phase.Launching }
        if (onMain { app.model.phase } == Phase.Ready) wait { app.model.signOut() }
        // The window that asks before signing out does this as well.
        onMain { app.router.reset() }
    }

    protected fun signIn(server: FakeServer) {
        signOut()
        wait { app.model.signIn("", server.address, "listener", "secret") }
        until("albums") { app.model.visibleAlbums.isNotEmpty() && !app.model.isSyncing }
    }
}
