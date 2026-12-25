package app.backwater.design

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.StartOffset
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp

object Motion {
    /** Things that move to their place. They do not bounce. */
    fun <Value> settle() = spring<Value>(dampingRatio = 1f, stiffness = 260f)
    fun <Value> quick() = spring<Value>(dampingRatio = 1f, stiffness = 520f)
    val press = tween<Float>(100)
}

/** Gives way a little under the finger. There is no ripple. */
fun Modifier.pressable(
    scale: Float = 0.97f, isEnabled: Boolean = true, role: Role? = Role.Button, label: String? = null, onLongClick: (() -> Unit)? = null, onClick: () -> Unit,
): Modifier = composed {
    val source = remember { MutableInteractionSource() }
    val isPressed by source.collectIsPressedAsState()
    val size by animateFloatAsState(if (isPressed) scale else 1f, Motion.press)
    val alpha by animateFloatAsState(if (isPressed) 0.82f else 1f, Motion.press)
    graphicsLayer {
        scaleX = size
        scaleY = size
        this.alpha = alpha
    }.then(
        if (onLongClick == null) Modifier.clickable(source, null, isEnabled, label, role, onClick)
        else Modifier.combinedClickable(source, null, isEnabled, label, role, onLongClick = onLongClick, onClick = onClick),
    )
}

/** The card behind the player bar, the search field and what floats above a page. */
@Composable
fun Modifier.chrome(shape: Shape): Modifier {
    val colors = Theme.colors
    return dropShadow(shape, Shadow(radius = 22.dp, color = Color.Black.copy(alpha = 0.14f), offset = DpOffset(0.dp, 8.dp)))
        .background(colors.surface, shape)
        .border(1.dp, colors.hairline, shape)
        .clip(shape)
}

fun Modifier.softShadow(shape: Shape, alpha: Float = 0.2f, radius: Dp = 26.dp): Modifier =
    dropShadow(shape, Shadow(radius = radius, color = Color.Black.copy(alpha = alpha), offset = DpOffset(0.dp, radius / 2)))

/** Text on one line unless told otherwise. */
@Composable
fun Line(text: String, style: TextStyle, color: Color, modifier: Modifier = Modifier, maxLines: Int = 1, align: TextAlign? = null) =
    Text(text, modifier, color, style = style, maxLines = maxLines, overflow = TextOverflow.Ellipsis, textAlign = align)

@Composable
fun Eyebrow(text: String, modifier: Modifier = Modifier, color: Color = Theme.colors.inkSoft) = Line(text.uppercase(), Theme.letters.eyebrow, color, modifier)

@Composable
fun Hairline(modifier: Modifier = Modifier) = Box(modifier.fillMaxWidth().height(1.dp).background(Theme.colors.hairline))

@Composable
fun IconButton(
    icon: ImageVector, label: String, modifier: Modifier = Modifier, size: Dp = 44.dp, iconSize: Dp = 22.dp,
    color: Color = Theme.colors.inkSoft, isEnabled: Boolean = true, onClick: () -> Unit,
) = Box(
    modifier.size(size).alpha(if (isEnabled) 1f else 0.4f).pressable(0.9f, isEnabled, onClick = onClick).semantics { contentDescription = label },
    contentAlignment = Alignment.Center,
) { Icon(icon, null, Modifier.size(iconSize), color) }

@Composable
fun CapsuleButton(
    text: String, modifier: Modifier = Modifier, icon: ImageVector? = null, isFilled: Boolean = false, isEnabled: Boolean = true, isBusy: Boolean = false, onClick: () -> Unit,
) {
    val colors = Theme.colors
    val content = if (isFilled) colors.background else colors.ink
    val shape = CircleShape
    Row(
        modifier.heightIn(min = 48.dp).alpha(if (isEnabled) 1f else 0.4f).pressable(isEnabled = isEnabled && !isBusy, onClick = onClick)
            .then(if (isFilled) Modifier.background(colors.ink, shape) else Modifier.background(colors.surface, shape).border(1.dp, colors.hairline, shape))
            .padding(horizontal = Space.standard),
        Arrangement.Center, Alignment.CenterVertically,
    ) {
        if (isBusy) Spinner(content) else {
            if (icon != null) {
                Icon(icon, null, Modifier.size(18.dp), content)
                Spacer(Modifier.width(Space.small))
            }
            Line(text, Theme.letters.strong, content)
        }
    }
}

/** A word that can be tapped, in the accent color. */
@Composable
fun TextButton(text: String, modifier: Modifier = Modifier, color: Color = Theme.colors.accent, style: TextStyle = Theme.letters.strong, isEnabled: Boolean = true, onClick: () -> Unit) = Box(
    modifier.defaultMinSize(minHeight = 44.dp).alpha(if (isEnabled) 1f else 0.4f).pressable(isEnabled = isEnabled, onClick = onClick), Alignment.Center,
) { Line(text, style, color) }

@Composable
fun Chip(text: String, isOn: Boolean, modifier: Modifier = Modifier, icon: ImageVector? = null, onClick: () -> Unit) {
    val colors = Theme.colors
    Row(
        modifier.height(38.dp).pressable(onClick = onClick).background(if (isOn) colors.ink else colors.raised, CircleShape).padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val color = if (isOn) colors.background else colors.ink
        Line(text, Theme.letters.footnote.copy(fontWeight = Theme.letters.name.fontWeight), color)
        if (icon != null) {
            Spacer(Modifier.width(Space.tight))
            Icon(icon, null, Modifier.size(14.dp), color)
        }
    }
}

@Composable
fun Spinner(color: Color = Theme.colors.inkSoft, size: Dp = 18.dp) = CircularProgressIndicator(Modifier.size(size), color, strokeWidth = 2.dp, trackColor = Color.Transparent)

@Composable
fun ProgressRing(value: Float, modifier: Modifier = Modifier, size: Dp = 22.dp) {
    val colors = Theme.colors
    val shown by animateFloatAsState(value.coerceIn(0f, 1f), Motion.settle())
    Canvas(modifier.size(size)) {
        val width = 2.2.dp.toPx()
        val area = Size(this.size.width - width, this.size.height - width)
        val corner = Offset(width / 2, width / 2)
        drawArc(colors.hairline, 0f, 360f, false, corner, area, style = Stroke(width))
        drawArc(colors.accent, -90f, 360 * shown, false, corner, area, style = Stroke(width, cap = StrokeCap.Round))
    }
}

/** Says why there is nothing here. */
@Composable
fun Placeholder(icon: ImageVector, title: String, text: String? = null, modifier: Modifier = Modifier, action: (@Composable () -> Unit)? = null) = Column(
    modifier.fillMaxWidth().padding(horizontal = Space.section, vertical = Space.section * 1.5f), Arrangement.spacedBy(Space.small), Alignment.CenterHorizontally,
) {
    Icon(icon, null, Modifier.size(36.dp), Theme.colors.inkFaint)
    Text(title, Modifier.semantics { heading() }, Theme.colors.ink, style = Theme.letters.heading, textAlign = TextAlign.Center)
    if (text != null) Text(text, color = Theme.colors.inkSoft, style = Theme.letters.detail, textAlign = TextAlign.Center)
    action?.invoke()
}

@Composable
fun LoadingRow(modifier: Modifier = Modifier) = Box(modifier.fillMaxWidth().padding(vertical = Space.section * 1.5f), Alignment.Center) { Spinner(size = 24.dp) }

/** Bars that move with the music. */
@Composable
fun PlayingBars(isMoving: Boolean, color: Color, modifier: Modifier = Modifier) {
    val heights = List(3) { bar ->
        if (isMoving) {
            rememberInfiniteTransition().animateFloat(0.3f, 1f, infiniteRepeatable(tween(420 + bar * 130), RepeatMode.Reverse, StartOffset(bar * 140))).value
        } else {
            listOf(0.45f, 1f, 0.65f)[bar]
        }
    }
    Canvas(modifier.size(18.dp)) {
        val width = size.width / 5
        heights.forEachIndexed { bar, height ->
            val top = size.height * (1 - height * 0.9f)
            drawRoundRect(color, Offset(bar * width * 2, top), Size(width, size.height - top), androidx.compose.ui.geometry.CornerRadius(width / 2))
        }
    }
}
