package app.backwater.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.backwater.design.IconButton
import app.backwater.design.Icons
import app.backwater.design.Space
import app.backwater.design.Theme
import app.backwater.design.softShadow
import app.backwater.resources.*
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import org.jetbrains.compose.resources.stringResource

private enum class End { Top, Bottom }

/** Three screens or more. The list only knows the lines in sight, so this is a guess from the one of middle height. */
private fun LazyListState.looksLong(): Boolean {
    val heights = layoutInfo.visibleItemsInfo.map { it.size }.sorted()
    return heights.isNotEmpty() && heights[(heights.size - 1) / 2].toLong() * layoutInfo.totalItemsCount > layoutInfo.viewportSize.height * 3L
}

/** The end that the finger is heading for. None on the first screen. */
private fun LazyListState.end(): End? {
    // The first screen can be one tall line, like the top of the library, or many short ones.
    val isDeep = firstVisibleItemIndex > 1 || firstVisibleItemScrollOffset > layoutInfo.viewportSize.height / 2
    return if (!isDeep) null else if (!canScrollForward || lastScrolledBackward) End.Top else End.Bottom
}

/** The way to the top or to the end of a long page in one tap. It comes with a scroll and leaves when the page has rested. */
@Composable
internal fun BoxScope.EndButton(list: LazyListState, bottom: Dp) {
    val total by remember(list) { derivedStateOf { list.layoutInfo.totalItemsCount } }
    // The guess changes with the lines in sight. A page that was long once stays long, or the button would go away below the finger.
    var isLong by remember(list, total) { mutableStateOf(false) }
    LaunchedEffect(list, total) {
        snapshotFlow { list.looksLong() }.first { it }
        isLong = true
    }
    val end by remember(list, total) { derivedStateOf { if (isLong) list.end() else null } }
    var isAwake by remember(list) { mutableStateOf(false) }
    // What it shows while it fades.
    var shown by remember(list) { mutableStateOf(End.Bottom) }
    LaunchedEffect(list.isScrollInProgress, end) {
        end?.let { shown = it }
        if (list.isScrollInProgress) isAwake = true
        else {
            delay(2500.milliseconds)
            isAwake = false
        }
    }
    AnimatedVisibility(isAwake && end != null, Modifier.align(Alignment.BottomCenter).padding(bottom = bottom + Space.small), fadeIn(), fadeOut()) {
        val isUp = shown == End.Top
        IconButton(
            if (isUp) Icons.ToTop else Icons.ToEnd, stringResource(if (isUp) Res.string.go_to_the_top else Res.string.go_to_the_end),
            Modifier.softShadow(CircleShape).background(Theme.colors.surface, CircleShape).border(1.dp, Theme.colors.hairline, CircleShape), size = 50.dp, color = Theme.colors.ink,
        ) { list.requestScrollToItem(if (isUp) 0 else list.layoutInfo.totalItemsCount - 1) }
    }
}
