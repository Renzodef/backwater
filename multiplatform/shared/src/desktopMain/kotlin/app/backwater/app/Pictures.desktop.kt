package app.backwater.app

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.toComposeImageBitmap
import kotlin.math.max
import kotlin.math.roundToInt
import org.jetbrains.skia.Image
import org.jetbrains.skia.Rect
import org.jetbrains.skia.SamplingMode
import org.jetbrains.skia.Surface

internal actual fun decodePicture(bytes: ByteArray, maxPixels: Int): ImageBitmap? {
    val image = try {
        Image.makeFromEncoded(bytes)
    } catch (_: IllegalArgumentException) {
        return null
    }
    val longest = max(image.width, image.height)
    if (longest <= maxPixels) return image.toComposeImageBitmap()
    val width = (image.width.toFloat() * maxPixels / longest).roundToInt().coerceAtLeast(1)
    val height = (image.height.toFloat() * maxPixels / longest).roundToInt().coerceAtLeast(1)
    return Surface.makeRasterN32Premul(width, height).use { surface ->
        surface.canvas.drawImageRect(
            image, Rect.makeWH(image.width.toFloat(), image.height.toFloat()), Rect.makeWH(width.toFloat(), height.toFloat()), SamplingMode.MITCHELL, null, true,
        )
        surface.makeImageSnapshot().toComposeImageBitmap()
    }
}
