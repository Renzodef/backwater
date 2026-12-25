package app.backwater.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.backwater.app.AppModel
import app.backwater.app.Phase
import app.backwater.design.BackwaterTheme
import app.backwater.design.Space
import app.backwater.design.Theme
import app.backwater.design.chrome
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.delay
import org.jetbrains.compose.resources.stringResource

/** The whole app. Phones and computers show the same. */
@Composable
fun BackwaterApp(model: AppModel, router: Router) = BackwaterTheme(model.preferences.theme, model.platform.isPhone) {
    CompositionLocalProvider(LocalModel provides model, LocalRouter provides router) {
        BoxWithConstraints(Modifier.fillMaxSize().background(Theme.colors.background)) {
            CompositionLocalProvider(LocalCompact provides (maxWidth < 700.dp)) {
                when (model.phase) {
                    Phase.Launching -> Box(Modifier.fillMaxSize(), Alignment.Center) { BrandMark(72.dp) }
                    Phase.SignedOut -> Onboarding()
                    Phase.Ready -> Shell()
                }
            }
        }
    }
}

@Composable
private fun Shell() {
    val router = LocalRouter.current
    val isCompact = LocalCompact.current
    val density = LocalDensity.current
    // How much of the end of a page lies under the dock, the bar of the system and the keyboard.
    var bottom by remember { mutableStateOf(0.dp) }
    Box(Modifier.fillMaxSize()) {
        // What lies under the player or the settings is not there for a screen reader.
        val covered = if (router.isPlayerOpen || router.settings.isNotEmpty()) Modifier.clearAndSetSemantics {} else Modifier
        val depth = router.pages.size
        AnimatedContent(router.pages.lastOrNull() to depth, covered, transitionSpec = {
            val side = if (targetState.second >= initialState.second) 1 else -1
            val isSearch = targetState.first is Page.Search || initialState.first is Page.Search
            if (isSearch) fadeIn(tween(160)) togetherWith fadeOut(tween(120))
            else (fadeIn(tween(240)) + slideInHorizontally(tween(280)) { it / 12 * side }) togetherWith (fadeOut(tween(160)) + slideOutHorizontally(tween(280)) { -it / 12 * side }) using SizeTransform(false)
        }, contentKey = { it.first?.id }) { (page, _) ->
            // Each page has its own background, so that none shines through while they change.
            Box(Modifier.fillMaxSize().background(Theme.colors.background)) {
                when (page) {
                    null -> LibraryScreen(bottom)
                    is Page.OfAlbum -> AlbumPage(page, bottom)
                    is Page.OfArtist -> ArtistPage(page, bottom)
                    is Page.OfPlaylist -> PlaylistPage(page, bottom)
                    is Page.OfShelf -> ShelfPage(page, bottom)
                    is Page.Search -> SearchPage(page, bottom)
                }
            }
        }
        val background = Theme.colors.background
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(bottom * 0.8f).background(Brush.verticalGradient(0f to background.copy(alpha = 0f), 1f to background.copy(alpha = 0.9f))))
        Column(
            covered.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom)).padding(bottom = Space.medium),
            Arrangement.spacedBy(Space.small), Alignment.CenterHorizontally,
        ) {
            Toast()
            Dock(Modifier.onGloballyPositioned { dock -> bottom = with(density) { (dock.findRootCoordinates().size.height - dock.positionInRoot().y).toDp() } })
        }
        AnimatedVisibility(router.isPlayerOpen, enter = slideInVertically(tween(340)) { it }, exit = slideOutVertically(tween(280)) { it }) { NowPlaying() }
        AnimatedVisibility(
            router.settings.isNotEmpty(),
            enter = if (isCompact) slideInVertically(tween(300)) { it } else fadeIn(tween(180)) + scaleIn(tween(180), 0.98f),
            exit = if (isCompact) slideOutVertically(tween(260)) { it } else fadeOut(tween(140)) + scaleOut(tween(140), 0.98f),
        ) { Settings() }
        QuestionWindow()
    }
}

/** What has just happened, in a few words that leave by themselves. */
@Composable
private fun Toast() {
    val model = LocalModel.current
    val message = model.library.message
    val notice = model.player.notice
    val text = message?.text() ?: notice?.let { stringResource(it.text) }
    LaunchedEffect(message, notice) {
        if (message == null && notice == null) return@LaunchedEffect
        delay(4.seconds)
        model.library.message = null
        model.player.clearNotice()
    }
    var last by remember { mutableStateOf("") }
    if (text != null) last = text
    AnimatedVisibility(text != null, enter = fadeIn() + slideInVertically { it / 2 }, exit = fadeOut() + slideOutVertically { it / 2 }) {
        Text(
            last, Modifier.padding(horizontal = Space.large).widthIn(max = 520.dp).chrome(RoundedCornerShape(22.dp)).padding(horizontal = Space.screen, vertical = Space.medium).semantics { liveRegion = LiveRegionMode.Polite },
            Theme.colors.ink, style = Theme.letters.detail,
        )
    }
}

/** What the keys of a computer do. True when a key was used. */
fun shortcut(event: KeyEvent, model: AppModel, router: Router): Boolean {
    if (event.type != KeyEventType.KeyDown || model.phase != Phase.Ready) return false
    val hasCommand = event.isCtrlPressed || event.isMetaPressed
    when {
        event.key == Key.Escape -> return router.escape()
        hasCommand && event.key == Key.F -> router.startSearch()
        hasCommand && event.key == Key.Comma -> router.openSettings()
        router.typing > 0 -> return false
        hasCommand && event.key == Key.DirectionRight -> model.player.next()
        hasCommand && event.key == Key.DirectionLeft -> model.player.previous()
        event.key == Key.Spacebar && !hasCommand && model.player.currentSong != null -> model.player.toggle()
        else -> return false
    }
    return true
}
