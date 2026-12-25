package app.backwater.design

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Matrix
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.PaintingStyle
import androidx.compose.ui.graphics.Path
import kotlin.math.PI
import kotlin.math.sin

/** Covers that are drawn instead of loaded: the ones of the invented library, and the one of Favorites. */
internal object ProceduralCover {
    fun render(seed: String, side: Int): ImageBitmap {
        var state = seed.encodeToByteArray().fold(1_469_598_103_934_665_603uL) { value, byte -> (value xor byte.toUByte().toULong()) * 1_099_511_628_211uL }
        fun random(): Float {
            state = state * 6_364_136_223_846_793_005uL + 1_442_695_040_888_963_407uL
            return ((state shr 11).toDouble() / (1L shl 53)).toFloat()
        }
        fun color(hue: Float, saturation: Float, brightness: Float) = Color.hsv(hue.mod(1f) * 360, saturation.coerceIn(0f, 1f), brightness.coerceIn(0f, 1f))

        val image = ImageBitmap(side, side)
        val canvas = Canvas(image)
        val size = side.toFloat()
        val hue = random()
        val isDark = random() > 0.45f
        val base = color(hue, 0.35f + random() * 0.4f, if (isDark) 0.16f + random() * 0.14f else 0.78f + random() * 0.16f)
        val ink = color(hue + 0.08f + random() * 0.4f, 0.5f + random() * 0.45f, if (isDark) 0.75f + random() * 0.2f else 0.2f + random() * 0.25f)
        val second = color(hue + 0.5f, 0.3f + random() * 0.5f, if (isDark) 0.45f else 0.55f)
        canvas.drawRect(Rect(Offset.Zero, Size(size, size)), fill(base))
        when ((random() * 5).toInt()) {
            0 -> {
                val center = Offset(size * (0.3f + random() * 0.4f), size * (0.3f + random() * 0.4f))
                for (ring in 1..5 + (random() * 9).toInt()) canvas.drawCircle(center, size * 0.07f * ring, line(ink, size * 0.004f * (1 + ring % 3)))
            }
            1 -> {
                val height = size * (0.25f + random() * 0.3f)
                canvas.drawRect(Rect(0f, size - height, size, size), fill(second))
                val radius = size * (0.16f + random() * 0.16f)
                canvas.drawCircle(Offset(size * (0.2f + random() * 0.5f), size * (0.35f + random() * 0.3f)), radius, fill(ink))
            }
            2 -> {
                val waves = 7 + (random() * 8).toInt()
                val amplitude = size * (0.02f + random() * 0.05f)
                val period = 1.5f + random() * 3
                for (wave in 0 until waves) {
                    val baseline = size * (0.12f + 0.76f * wave / (waves - 1))
                    val path = Path()
                    path.moveTo(0f, baseline)
                    for (step in 1..60) {
                        val part = step / 60f
                        path.lineTo(size * part, baseline + sin(part * 2 * PI.toFloat() * period + wave * 0.6f) * amplitude * sin(part * PI.toFloat()))
                    }
                    canvas.drawPath(path, line(ink, size * 0.006f))
                }
            }
            3 -> {
                val columns = 3 + (random() * 4).toInt()
                val cell = size / columns
                for (row in 0 until columns) for (column in 0 until columns) if (random() > 0.45f) {
                    val rect = Rect(column * cell, row * cell, (column + 1) * cell, (row + 1) * cell).deflate(cell * 0.18f)
                    if (random() > 0.5f) canvas.drawOval(rect, fill(ink)) else canvas.drawRect(rect, fill(ink))
                }
            }
            else -> {
                var x = 0f
                while (x < size) {
                    val width = size * (0.02f + random() * 0.12f)
                    if (random() > 0.4f) canvas.drawRect(Rect(x, 0f, x + width, size), fill(if (random() > 0.75f) second else ink))
                    x += width + size * 0.02f
                }
            }
        }
        return image
    }

    fun favorites(side: Int): ImageBitmap {
        val image = ImageBitmap(side, side)
        val canvas = Canvas(image)
        val size = side.toFloat()
        canvas.drawRect(Rect(Offset.Zero, Size(size, size)), fill(Color(0.063f, 0.369f, 0.333f)))
        val heart = Path().apply {
            moveTo(0.5f, 0.96f)
            cubicTo(0.17f, 0.72f, 0f, 0.55f, 0f, 0.34f)
            cubicTo(0f, 0.16f, 0.12f, 0.04f, 0.28f, 0.04f)
            cubicTo(0.38f, 0.04f, 0.46f, 0.09f, 0.5f, 0.17f)
            cubicTo(0.54f, 0.09f, 0.62f, 0.04f, 0.72f, 0.04f)
            cubicTo(0.88f, 0.04f, 1f, 0.16f, 1f, 0.34f)
            cubicTo(1f, 0.55f, 0.83f, 0.72f, 0.5f, 0.96f)
            close()
            transform(Matrix().apply {
                translate(size * 0.29f, size * 0.29f)
                scale(size * 0.42f, size * 0.42f)
            })
        }
        canvas.drawPath(heart, fill(Color(0.968f, 0.956f, 0.933f)))
        return image
    }

    private fun fill(color: Color) = Paint().apply { this.color = color; isAntiAlias = true }

    private fun line(color: Color, width: Float) = fill(color).apply {
        style = PaintingStyle.Stroke
        strokeWidth = width
    }
}
