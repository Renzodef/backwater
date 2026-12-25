package app.backwater.android

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import app.backwater.app.AndroidPlatform
import app.backwater.app.AppModel
import app.backwater.app.DemoLibrary
import app.backwater.app.Platform
import app.backwater.app.SpokenMatch
import app.backwater.app.isReadyForRequest
import app.backwater.app.play
import app.backwater.audio.AudioEngine
import app.backwater.audio.SilentEngine
import app.backwater.ui.LibraryFolders
import app.backwater.ui.Router
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Holds the player and everything around it, so that music goes on when the screens are gone. */
class BackwaterApplication : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val platform by lazy { AndroidPlatform(this, BuildConfig.VERSION_NAME) }

    /** An invented library without a server and without sound. For pictures of the app, not in the version for users. */
    var isDemo = false
        private set

    val model: AppModel by lazy { if (isDemo) AppModel(DemoPlatform(platform, scope), scope, isDemo = true) else AppModel(platform, scope) }
    val router by lazy { Router(model) }
    /** What the notification, a watch, a headset or a car talks to. */
    val controls by lazy {
        val player = model.player
        SystemControls(checkNotNull(platform.engine).player, player) { CoverProvider.address(this, it) }
    }
    val folders by lazy { LibraryFolders(model) }
    private val widget by lazy { WidgetWriter(this) }
    private val downloads by lazy { DownloadKeeper(this) }
    private var hasStarted = false

    /** True without opening the account, for what has to be decided at once. */
    val hasAccount: Boolean get() = isDemo || File(noBackupFilesDir, "account").isFile

    /** The app is on the screen. Android allows more then. */
    val isVisible: Boolean get() = screens > 0
    /** A new screen can start before the one it replaces has stopped. */
    private var screens by mutableIntStateOf(0)

    fun screenStarted() {
        screens++
    }

    fun screenStopped() {
        screens--
    }

    override fun onCreate() {
        super.onCreate()
        // The screens tell everyone that something has changed. Without screens, nobody else does.
        val isTold = AtomicBoolean(false)
        Snapshot.registerGlobalWriteObserver {
            if (isTold.compareAndSet(false, true)) scope.launch(Dispatchers.Main) {
                isTold.set(false)
                Snapshot.sendApplyNotifications()
            }
        }
    }

    fun start(wantsDemo: Boolean = false) {
        if (hasStarted) return
        hasStarted = true
        isDemo = wantsDemo && BuildConfig.DEBUG
        model.setInUse(users.isNotEmpty())
        model.player.onChange = {
            if (!isDemo) controls.refresh()
            widget.refresh()
        }
        if (isDemo) {
            DemoLibrary.fill(model)
        } else {
            scope.launch { model.start() }
            downloads.watch()
        }
    }

    private val users = mutableSetOf<Any>()

    /** The library stays up to date while the app is on the screen or a car is connected. */
    fun setInUse(user: Any, value: Boolean) {
        if (value) users += user else users -= user
        if (!isDemo) model.setInUse(users.isNotEmpty())
    }

    /** A button of the widget. Without a queue the favorites start. */
    suspend fun press(isNext: Boolean) {
        val player = model.player
        when {
            !model.isReadyForRequest() -> return
            player.queue.isEmpty -> model.play(SpokenMatch.Anything)
            isNext -> player.next()
            else -> player.toggle()
        }
    }

    /** The system shows these names in its settings, in the language it has now. */
    fun makeChannels() = getSystemService(NotificationManager::class.java).createNotificationChannels(
        listOf(
            NotificationChannel(DOWNLOADS, getString(R.string.downloads), NotificationManager.IMPORTANCE_LOW),
            NotificationChannel(PlaybackService.WAITING, getString(R.string.start_of_music), NotificationManager.IMPORTANCE_LOW),
        ).onEach { it.setShowBadge(false) },
    )

    private class DemoPlatform(base: Platform, private val scope: CoroutineScope) : Platform by base {
        override fun makeEngine(): AudioEngine = SilentEngine(scope)
    }

    companion object {
        const val DOWNLOADS = "downloads"
    }
}
