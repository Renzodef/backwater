package app.backwater.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.FloatState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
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
import androidx.compose.ui.unit.coerceIn
import androidx.compose.ui.unit.dp
import app.backwater.core.GroupTitle
import app.backwater.design.Line
import app.backwater.design.Motion
import app.backwater.design.Space
import app.backwater.design.Theme
import app.backwater.design.softShadow
import app.backwater.resources.*
import kotlin.math.abs
import kotlin.math.exp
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

/** How much room the marks take. A thumb needs more than what can be seen, so the rest lies over the edge of the page. */
private class Measures(val least: Dp, val ideal: Dp, val width: Dp)

private enum class Marking {
    Dots, Letters, Years;

    // Letters stand closer together, so that none of the alphabet is left out.
    fun measures(isPhone: Boolean): Measures = when (this) {
        Dots -> Measures(24.dp, 36.dp, if (isPhone) 44.dp else 32.dp)
        Letters -> if (isPhone) Measures(15.dp, 36.dp, 60.dp) else Measures(15.dp, 30.dp, 40.dp)
        Years -> if (isPhone) Measures(26.dp, 38.dp, 60.dp) else Measures(22.dp, 34.dp, 48.dp)
    }

    companion object {
        fun of(stops: List<Stop>) = if (stops.any { it.title is GroupTitle.Letter }) Letters else if (stops.any { it.title is GroupTitle.Year }) Years else Dots
    }
}

/** The scale at the right edge. A finger on it moves through the letters, months or years of a long list. */
@Composable
internal fun BoxScope.JumpRail(listing: Listing, top: Dp, bottom: Dp) {
    val list = LocalRouter.current.library
    val touch = LocalHapticFeedback.current
    val stops = listing.stops
    // The line has to come out below the bar at the top.
    val bar = with(LocalDensity.current) { 44.dp.roundToPx() }
    val marking = remember(stops) { Marking.of(stops) }
    val measures = marking.measures(LocalModel.current.platform.isPhone)
    val width = measures.width
    var isHeld by remember { mutableStateOf(false) }
    val finger = remember { mutableFloatStateOf(0f) }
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
            val height = (measures.ideal * stops.size).coerceAtMost(maxHeight)
            val scale = with(LocalDensity.current) { JumpScale(height.toPx().toDouble(), stops.size, measures.least.toPx().toDouble()) }
            val label = stringResource(Res.string.jump_to)
            val name = stops[current].title.text()
            val move by rememberUpdatedState { y: Float ->
                finger.floatValue = y
                jump(scale.stopAt(y.toDouble()))
            }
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
            ) { Marks(stops, marking, scale, current, isHeld, finger) }
            val held = chosen
            if (held != null) {
                Box(
                    Modifier.align(Alignment.TopEnd).offset {
                        val start = (constraints.maxHeight - height.toPx()) / 2
                        IntOffset(-(width + Space.small).roundToPx(), (start + scale.position(held) - 24.dp.toPx()).roundToInt())
                    }.softShadow(CircleShape).background(Theme.colors.ink, CircleShape).heightIn(min = 48.dp).padding(horizontal = Space.screen),
                    Alignment.Center,
                ) { Line(stops[held].title.text(), Theme.letters.title, Theme.colors.background) }
            }
        }
    }
}

@Composable
private fun Marks(stops: List<Stop>, marking: Marking, scale: JumpScale, current: Int, isHeld: Boolean, finger: FloatState) {
    val colors = Theme.colors
    val marks = remember(stops, scale) { List(scale.slots, scale::stopOfSlot) }
    val nearest = marks.indices.minByOrNull { abs(marks[it] - current) }
    val touch = animateFloatAsState(if (isHeld) 1f else 0f, Motion.quick())
    val slotHeight = (scale.height / scale.slots).toFloat()
    // They do not follow the size of the text, because the room for them is fixed.
    val letters = with(LocalDensity.current) {
        val size = if (marking == Marking.Years) 12.dp else (slotHeight.toDp() * 0.95f).coerceIn(13.dp, 21.dp)
        Theme.letters.caption.copy(fontSize = size.toSp(), lineHeight = (size * 1.2f).toSp(), fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum")
    }
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.End) {
        for ((slot, stop) in marks.withIndex()) {
            val isCurrent = slot == nearest
            // The marks below the finger grow and step out from under it.
            val moves = Modifier.graphicsLayer {
                val distance = ((slot + 0.5f) * slotHeight - finger.floatValue) / 38.dp.toPx()
                val nearness = touch.value * exp(-distance * distance)
                transformOrigin = TransformOrigin(1f, 0.5f)
                scaleX = 1 + 0.8f * nearness
                scaleY = scaleX
                translationX = -32.dp.toPx() * nearness
            }
            Box(Modifier.weight(1f).then(moves), Alignment.Center) {
                val mark = stops[stop].title.mark
                if (mark == null) {
                    Box(Modifier.width(Space.screen), Alignment.Center) {
                        Box(Modifier.size(if (isCurrent) 11.dp else 6.dp).background(if (isCurrent) colors.accent else colors.inkFaint, CircleShape))
                    }
                } else if (marking == Marking.Years) {
                    // Wider than the margin of the page, so it also has to be readable above a cover.
                    Box(Modifier.padding(end = 2.dp).background(colors.background.copy(alpha = 0.9f), CircleShape).padding(horizontal = 5.dp, vertical = 2.dp)) {
                        Line(mark, letters, if (isCurrent) colors.accent else colors.ink)
                    }
                } else {
                    // The widest letters take a little more than the margin of the page.
                    Box(Modifier.widthIn(min = Space.screen), Alignment.Center) { Line(mark, letters, if (isCurrent) colors.accent else colors.ink) }
                }
            }
        }
    }
}
