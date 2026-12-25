package app.backwater.android

import android.app.SearchManager
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.core.content.edit
import androidx.core.view.WindowCompat
import androidx.lifecycle.lifecycleScope
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import app.backwater.app.Message
import app.backwater.app.ThemeChoice
import app.backwater.app.find
import app.backwater.app.isReadyForRequest
import app.backwater.app.play
import app.backwater.ui.BackwaterApp
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val app get() = application as BackwaterApplication
    /** Starts the service that keeps the music going, and shows it in the notification. */
    private var connection: ListenableFuture<MediaController>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        keepTheFirstFieldQuiet()
        app.start(wantsDemo = intent.getBooleanExtra("demo", false))
        // Turning the phone makes the screen anew, but nobody has asked for anything again.
        if (savedInstanceState == null) answer(intent)
        lifecycleScope.launch { snapshotFlow { app.model.downloads.work != null }.first { it }.let { askForNotifications() } }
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

    /** Before Android 9 a new window gives the focus to its first field, which here would open the search and the keyboard. */
    private fun keepTheFirstFieldQuiet() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) return
        findViewById<ViewGroup>(android.R.id.content).apply {
            isFocusableInTouchMode = true
            descendantFocusability = ViewGroup.FOCUS_BEFORE_DESCENDANTS
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        answer(intent)
    }

    /** An assistant has opened the app with the name of something to play. */
    private fun answer(intent: Intent) {
        if (intent.action != MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH) return
        val words = intent.getStringExtra(SearchManager.QUERY).orEmpty()
        app.scope.launch {
            val model = app.model
            if (!model.isReadyForRequest()) return@launch
            val match = model.find(spokenRequest(words, intent.extras))
            if (match != null && model.play(match)) return@launch app.router.openPlayer()
            // The player would lie over the answer.
            app.router.isPlayerOpen = false
            model.library.message = if (match == null) Message(Message.Kind.NothingFound, words) else Message(Message.Kind.NothingToPlay)
        }
    }

    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    /** Asked with the first download and never again. Without it the downloads go on as well, only unseen. */
    private fun askForNotifications() {
        val memory = getSharedPreferences("asked", MODE_PRIVATE)
        if (DownloadKeeper.mayNotify(this) || memory.getBoolean(NOTIFICATIONS, false)) return
        memory.edit { putBoolean(NOTIFICATIONS, true) }
        permission.launch(NOTIFICATIONS)
    }

    override fun onStart() {
        super.onStart()
        app.isVisible = true
        if (app.isDemo) return
        app.setInUse(this, true)
        connection = MediaController.Builder(this, SessionToken(this, ComponentName(this, PlaybackService::class.java))).buildAsync()
    }

    override fun onStop() {
        connection?.let(MediaController::releaseFuture)
        connection = null
        app.setInUse(this, false)
        app.isVisible = false
        super.onStop()
    }

    private companion object {
        const val NOTIFICATIONS = "android.permission.POST_NOTIFICATIONS"
    }
}
