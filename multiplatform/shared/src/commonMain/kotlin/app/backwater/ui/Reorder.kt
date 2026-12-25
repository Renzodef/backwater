package app.backwater.ui

import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import app.backwater.design.Icons
import app.backwater.design.Theme
import kotlinx.coroutines.delay

/** Lets lines of a list be pulled to another place by their handle. */
@Stable
class Reorder(private val list: LazyListState) {
    var ids: List<String> = emptyList()
    var onMove: (from: Int, to: Int) -> Unit = { _, _ -> }
    var onEnd: () -> Unit = {}
    var held by mutableStateOf<String?>(null)
        private set
    var distance by mutableFloatStateOf(0f)
        private set
    /** How fast the list has to follow, because the line is at its edge. */
    var push by mutableFloatStateOf(0f)
        private set

    fun start(id: String) {
        held = id
        distance = 0f
    }

    fun drag(by: Float) {
        distance += by
        val line = list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == held } ?: return
        val top = line.offset + distance
        val middle = top + line.size / 2
        val from = ids.indexOf(held)
        val target = list.layoutInfo.visibleItemsInfo.firstOrNull { it.key != held && middle > it.offset && middle < it.offset + it.size }
        val to = ids.indexOf(target?.key)
        if (from >= 0 && to >= 0 && target != null) {
            // Otherwise the list would follow the line that leaves the top.
            val first = list.firstVisibleItemIndex
            if (line.index == first || target.index == first) list.requestScrollToItem(first, list.firstVisibleItemScrollOffset)
            distance += line.offset - target.offset
            onMove(from, to)
        }
        val start = list.layoutInfo.viewportStartOffset + list.layoutInfo.beforeContentPadding
        val end = list.layoutInfo.viewportEndOffset - list.layoutInfo.afterContentPadding
        push = if (top < start) (top - start) / 8 else if (top + line.size > end) (top + line.size - end) / 8 else 0f
    }

    fun end() {
        held = null
        distance = 0f
        push = 0f
        onEnd()
    }

    internal suspend fun follow() {
        while (push != 0f) {
            distance += list.scrollBy(push.coerceIn(-28f, 28f))
            delay(16)
            if (held != null) drag(0f)
        }
    }
}

@Composable
fun rememberReorder(list: LazyListState, ids: List<String>, onMove: (Int, Int) -> Unit, onEnd: () -> Unit = {}): Reorder {
    val state = remember(list) { Reorder(list) }
    state.ids = ids
    state.onMove = onMove
    state.onEnd = onEnd
    LaunchedEffect(state, state.push != 0f) { state.follow() }
    return state
}

/** The line that is held floats above the others, which make room for it. */
@Composable
fun LazyItemScope.movable(state: Reorder, id: String): Modifier =
    if (state.held == id) Modifier.zIndex(1f).graphicsLayer { translationY = state.distance } else Modifier.animateItem()

@Composable
fun Handle(state: Reorder, id: String, label: String) {
    val touch = LocalHapticFeedback.current
    val current by rememberUpdatedState(id)
    Box(
        Modifier.size(44.dp).semantics { contentDescription = label }.pointerInput(state) {
            detectVerticalDragGestures(
                {
                    touch.performHapticFeedback(HapticFeedbackType.LongPress)
                    state.start(current)
                },
                state::end, state::end,
            ) { change, amount ->
                change.consume()
                state.drag(amount)
            }
        },
        Alignment.Center,
    ) { Icon(Icons.Grip, null, Modifier.size(20.dp), Theme.colors.inkFaint) }
}
