package app.backwater.android

import android.content.ComponentName
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.core.view.WindowCompat
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import app.backwater.app.ThemeChoice
import app.backwater.ui.BackwaterApp
import com.google.common.util.concurrent.ListenableFuture

class MainActivity : ComponentActivity() {
    private val app get() = application as BackwaterApplication
    /** Starts the service that keeps the music going, and shows it in the notification. */
    private var connection: ListenableFuture<MediaController>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        app.start(wantsDemo = intent.getBooleanExtra("demo", false))
        setContent {
            BackHandler(app.router.canGoBack) { app.router.back() }
            val isDark = when (app.model.preferences.theme) {
                ThemeChoice.System -> isSystemInDarkTheme()
                ThemeChoice.Light -> false
                ThemeChoice.Dark -> true
            }
            val hasDarkTop = isDark || (app.router.isPlayerOpen && app.router.settings.isEmpty())
            SideEffect {
                val bars = WindowCompat.getInsetsController(window, window.decorView)
                bars.isAppearanceLightStatusBars = !hasDarkTop
                bars.isAppearanceLightNavigationBars = !hasDarkTop
            }
            // The tests on a phone find parts of the screen by their name.
            Box(Modifier.semantics { testTagsAsResourceId = true }) { BackwaterApp(app.model, app.router) }
        }
    }

    override fun onStart() {
        super.onStart()
        if (app.isDemo) return
        app.model.setInUse(true)
        connection = MediaController.Builder(this, SessionToken(this, ComponentName(this, PlaybackService::class.java))).buildAsync()
    }

    override fun onStop() {
        connection?.let(MediaController::releaseFuture)
        connection = null
        if (!app.isDemo) app.model.setInUse(false)
        super.onStop()
    }
}
