package app.backwater.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.Dp
import app.backwater.app.CoverDetail
import app.backwater.design.Icons
import app.backwater.design.Radius
import app.backwater.design.Theme
import kotlin.math.min
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A cover, or a quiet square while there is none. */
@Composable
fun Artwork(id: String?, detail: CoverDetail, modifier: Modifier = Modifier, corner: Dp = Radius.artwork, isCircle: Boolean = false, shape: Shape = if (isCircle) CircleShape else RoundedCornerShape(corner)) {
    val covers = LocalModel.current.covers
    val isOffline = LocalModel.current.isOffline
    var picture by remember(id, detail) { mutableStateOf(id?.let { covers.cached(it, detail) }) }
    LaunchedEffect(id, detail, covers.revision, isOffline) {
        if (id.isNullOrEmpty()) return@LaunchedEffect
        if (picture == null) picture = CoverDetail.entries.firstNotNullOfOrNull { covers.cached(id, it) }
        covers.load(id, detail)?.let { picture = it }
    }
    Box(modifier.aspectRatio(1f).clip(shape).background(Theme.colors.raised), Alignment.Center) {
        val shown = picture
        if (shown != null) Image(shown, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, filterQuality = FilterQuality.Medium)
        else Icon(if (isCircle) Icons.Artist else Icons.Note, null, Modifier.fillMaxSize(0.4f), Theme.colors.inkFaint)
    }
}

/** The colors of a cover: the averages of its four quarters. */
class CoverColors(val quarters: List<Color>) {
    /** Dark enough for white text, whatever the cover is like. */
    fun behindText(quarter: Int): Color {
        val color = quarters[quarter]
        val light = color.luminance()
        return lerp(color, Color(0.04f, 0.04f, 0.05f), if (light > 0.28f) min(0.82f, 0.45f + 0.5f * light) else 0.35f)
    }

    companion object {
        val neutral = CoverColors(listOf(Color(0.16f, 0.15f, 0.14f), Color(0.13f, 0.13f, 0.13f), Color(0.11f, 0.11f, 0.12f), Color(0.09f, 0.09f, 0.09f)))

        fun of(image: ImageBitmap): CoverColors {
            val pixels = image.toPixelMap()
            fun average(left: Int, top: Int): Color {
                val width = image.width / 2
                val height = image.height / 2
                var red = 0f
                var green = 0f
                var blue = 0f
                var count = 0
                val step = maxOf(1, width / 24)
                for (y in top * height until (top + 1) * height step step) for (x in left * width until (left + 1) * width step step) {
                    val color = pixels[x, y]
                    red += color.red
                    green += color.green
                    blue += color.blue
                    count++
                }
                return if (count == 0) neutral.quarters[0] else Color(red / count, green / count, blue / count)
            }
            return CoverColors(listOf(average(0, 0), average(1, 0), average(0, 1), average(1, 1)))
        }
    }
}

/** Null until the cover has been read. */
@Composable
fun coverColors(id: String?): CoverColors? {
    val covers = LocalModel.current.covers
    var colors by remember { mutableStateOf<CoverColors?>(null) }
    LaunchedEffect(id, covers.revision) {
        val picture = id?.let { covers.load(it, CoverDetail.Thumbnail) }
        colors = picture?.let { withContext(Dispatchers.Default) { CoverColors.of(it) } }
    }
    return colors
}
