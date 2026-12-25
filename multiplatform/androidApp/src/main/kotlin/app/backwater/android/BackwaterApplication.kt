package app.backwater.android

import android.app.Application
import app.backwater.app.AndroidPlatform
import app.backwater.app.AppModel
import app.backwater.app.DemoLibrary
import app.backwater.app.Platform
import app.backwater.audio.AudioEngine
import app.backwater.audio.SilentEngine
import app.backwater.ui.Router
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
    /** What the notification, a watch or a headset talks to. */
    val controls by lazy { SystemControls(checkNotNull(platform.engine).player, model.player) }
    private var hasStarted = false

    fun start(wantsDemo: Boolean = false) {
        if (hasStarted) return
        hasStarted = true
        isDemo = wantsDemo && BuildConfig.DEBUG
        if (isDemo) DemoLibrary.fill(model) else scope.launch { model.start() }
    }

    private class DemoPlatform(base: Platform, private val scope: CoroutineScope) : Platform by base {
        override fun makeEngine(): AudioEngine = SilentEngine(scope)
    }
}
