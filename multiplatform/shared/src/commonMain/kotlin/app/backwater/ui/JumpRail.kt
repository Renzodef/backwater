package app.backwater.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.coerceAtMost
import androidx.compose.ui.unit.dp
import app.backwater.core.GroupTitle
import app.backwater.design.Line
import app.backwater.design.Space
import app.backwater.design.Theme
import app.backwater.design.softShadow
import app.backwater.resources.*
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import org.jetbrains.compose.resources.stringResource

/** Where the marks of the scale are, and which stop belongs to a place on it. [step] is the least room for one mark. */
data class JumpScale(val height: Double, val count: Int, val step: Double) {
    /** How many marks fit. With more stops than that, a mark stands for the nearest one. */
    val slots: Int get() = min(count, max(2, (height / step).toInt()))
    private val slotHeight: Double get() = height / max(slots, 1)

    fun stopOfSlot(slot: Int): Int = stopAt((slot + 0.5) * slotHeight)

    /** The middle of a mark leads to its own stop, and the ends of the scale to the first and the last. */
    fun stopAt(y: Double): Int {
        if (count < 2 || height <= slotHeight) return 0
        val part = (y - slotHeight / 2) / (height - slotHeight)
        return (part.coerceIn(0.0, 1.0) * (count - 1)).roundToInt()
    }

    fun position(stop: Int): Double = if (count < 2) height / 2 else slotHeight / 2 + (height - slotHeight) * stop / (count - 1)
}

/** The stop that the top of the list has reached. Below zero before the first one. */
internal fun Listing.stopAt(firstVisible: Int): Int = stops.indexOfLast { it.line <= firstVisible - HEADER + 1 }

/** The scale at the right edge. A finger on it moves through the letters, months or years of a long list. */
@Composable
internal fun BoxScope.JumpRail(listing: Listing, top: Dp, bottom: Dp) {
    val list = LocalRouter.current.library
    val touch = LocalHapticFeedback.current
    val stops = listing.stops
    // The line has to come out below the bar at the top.
    val bar = with(LocalDensity.current) { 44.dp.roundToPx() }
    /** A thumb needs more room than the marks take. The rest lies over the edge of the page. */
    val width = if (LocalModel.current.platform.isPhone) 44.dp else 32.dp
    var isHeld by remember { mutableStateOf(false) }
    var chosen by remember(listing) { mutableStateOf<Int?>(null) }
    val isDeep by remember { derivedStateOf { list.firstVisibleItemIndex >= HEADER - 1 } }
    val reached by remember(listing) { derivedStateOf { listing.stopAt(list.firstVisibleItemIndex).coerceAtLeast(0) } }
    val current = chosen ?: reached
    val isShown = isDeep || isHeld

    fun jump(stop: Int) {
        if (stop == chosen) return
        chosen = stop
        touch.performHapticFeedback(HapticFeedbackType.SegmentTick)
        list.requestScrollToItem(stops[stop].line + HEADER, -bar)
    }
    // After a short tap there is still time to read the name.
    LaunchedEffect(isHeld, chosen) {
        if (isHeld || chosen == null) return@LaunchedEffect
        delay(500.milliseconds)
        chosen = null
    }

    AnimatedVisibility(isShown, Modifier.align(Alignment.CenterEnd).padding(top = top, bottom = bottom + Space.small), fadeIn(), fadeOut()) {
        BoxWithConstraints(contentAlignment = Alignment.CenterEnd) {
            // Letters stand closer together, so that none of the alphabet is left out.
            val hasLetters = stops.any { it.title is GroupTitle.Letter }
            val height = ((if (hasLetters) 22.dp else 36.dp) * stops.size).coerceAtMost(maxHeight)
            val scale = with(LocalDensity.current) { JumpScale(height.toPx().toDouble(), stops.size, (if (hasLetters) 15.dp else 24.dp).toPx().toDouble()) }
            val label = stringResource(Res.string.jump_to)
            val name = stops[current].title.text()
            val move by rememberUpdatedState { y: Float -> jump(scale.stopAt(y.toDouble())) }
            // While it goes away it does not take a touch from what lies below.
            val gestures = if (!isShown) Modifier else Modifier.scrollable(list, Orientation.Vertical, reverseDirection = true).pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    isHeld = true
                    try {
                        move(down.position.y)
                        while (true) {
                            val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                            change.consume()
                            if (!change.pressed) break
                            move(change.position.y)
                        }
                    } finally {
                        isHeld = false
                    }
                }
            }
            Box(
                Modifier.testTag("scale").width(width).height(height).semantics {
                    contentDescription = label
                    stateDescription = name
                    progressBarRangeInfo = ProgressBarRangeInfo(current.toFloat(), 0f..stops.lastIndex.toFloat(), max(0, stops.size - 2))
                    setProgress { value -> jump(value.roundToInt().coerceIn(0, stops.lastIndex)).let { true } }
                }.then(gestures),
                Alignment.CenterEnd,
            ) { Marks(stops, scale, current) }
            val held = chosen
            if (held != null) {
                Box(
                    Modifier.align(Alignment.TopEnd).offset {
                        val start = (constraints.maxHeight - height.toPx()) / 2
                        IntOffset(-(width + Space.small).roundToPx(), (start + scale.position(held) - 24.dp.toPx()).roundToInt())
                    }.softShadow(CircleShape).background(Theme.colors.ink, CircleShape).heightIn(min = 48.dp).padding(horizontal = Space.screen),
                    Alignment.Center,
                ) { Line(stops[held].title.text(), Theme.letters.subheading, Theme.colors.background) }
            }
        }
    }
}

@Composable
private fun Marks(stops: List<Stop>, scale: JumpScale, current: Int) {
    val colors = Theme.colors
    val marks = remember(stops, scale) { List(scale.slots, scale::stopOfSlot) }
    val nearest = marks.indices.minByOrNull { abs(marks[it] - current) }
    // The marks keep their size, because there is no room for larger ones.
    val letters = with(LocalDensity.current) { Theme.letters.caption.copy(fontSize = 11.dp.toSp(), lineHeight = 13.dp.toSp(), fontWeight = FontWeight.SemiBold) }
    Column(Modifier.width(Space.screen).fillMaxHeight(), horizontalAlignment = Alignment.CenterHorizontally) {
        for ((slot, stop) in marks.withIndex()) {
            val isCurrent = slot == nearest
            Box(Modifier.weight(1f).fillMaxWidth(), Alignment.Center) {
                val title = stops[stop].title
                if (title is GroupTitle.Letter) Line(title.letter, letters, if (isCurrent) colors.accent else colors.inkSoft)
                else Box(Modifier.size(if (isCurrent) 11.dp else 6.dp).background(if (isCurrent) colors.accent else colors.inkFaint, CircleShape))
            }
        }
    }
}
