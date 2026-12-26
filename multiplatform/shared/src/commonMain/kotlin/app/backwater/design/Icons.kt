package app.backwater.design

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Drawn for this app on a square of 24 units: thin lines with round ends, solid shapes for playing. */
object Icons {
    private class Drawing(name: String) {
        val builder = ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
        val ink = SolidColor(Color.Black)

        fun line(path: String, width: Float = 1.7f) {
            builder.addPath(addPathNodes(path), stroke = ink, strokeLineWidth = width, strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round)
        }

        fun solid(path: String, round: Float = 0f) {
            builder.addPath(
                addPathNodes(path), fill = ink, stroke = if (round > 0) ink else null, strokeLineWidth = round,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
            )
        }

        fun dot(x: Float, y: Float, radius: Float) = solid(circle(x, y, radius))
    }

    private fun circle(x: Float, y: Float, r: Float) = "M${x - r},${y}a$r,$r 0 1,0 ${2 * r},0a$r,$r 0 1,0 ${-2 * r},0z"

    private fun icon(name: String, draw: Drawing.() -> Unit): Lazy<ImageVector> = lazy(LazyThreadSafetyMode.PUBLICATION) { Drawing(name).apply(draw).builder.build() }

    // Playing
    val Play by icon("Play") { solid("M8,5.6 L18.4,12 L8,18.4z", 1.6f) }
    val Pause by icon("Pause") { solid("M7.6,6h1.6v12h-1.6z M14.8,6h1.6v12h-1.6z", 1.6f) }
    val Next by icon("Next") { solid("M3.8,7.2 L11.4,12 L3.8,16.8z M12.6,7.2 L20.2,12 L12.6,16.8z", 1.4f) }
    val Previous by icon("Previous") { solid("M20.2,7.2 L12.6,12 L20.2,16.8z M11.4,7.2 L3.8,12 L11.4,16.8z", 1.4f) }
    val Shuffle by icon("Shuffle") {
        line("M3,7.5h2.6c1.7,0 2.9,0.8 3.8,2.2l3,4.6c0.9,1.4 2.1,2.2 3.8,2.2H20.6 M3,16.5h2.6c1.2,0 2.2,-0.4 3,-1.2 M13.2,8.7c0.8,-0.8 1.8,-1.2 3,-1.2H20.6")
        line("M18.4,5.1 L20.8,7.5 L18.4,9.9 M18.4,14.1 L20.8,16.5 L18.4,18.9")
    }
    val Repeat by icon("Repeat") {
        line("M4,11.4V10c0,-1.9 1.4,-3.2 3.2,-3.2H19.6 M20,12.6V14c0,1.9 -1.4,3.2 -3.2,3.2H4.4")
        line("M17.2,4.3 L19.8,6.8 L17.2,9.3 M6.8,14.7 L4.2,17.2 L6.8,19.7")
    }
    val RepeatOne by icon("RepeatOne") {
        line("M4,11.4V10c0,-1.9 1.4,-3.2 3.2,-3.2H19.6 M20,12.6V14c0,1.9 -1.4,3.2 -3.2,3.2H4.4")
        line("M17.2,4.3 L19.8,6.8 L17.2,9.3 M6.8,14.7 L4.2,17.2 L6.8,19.7")
        line("M11.1,10.9 L12.4,10.1V14", 1.5f)
    }

    // Songs
    private const val HEART = "M12,19.6C7.2,16.4 4,13.4 4,9.7C4,7.3 5.8,5.5 8.1,5.5C9.7,5.5 11.1,6.3 12,7.7C12.9,6.3 14.3,5.5 15.9,5.5C18.2,5.5 20,7.3 20,9.7C20,13.4 16.8,16.4 12,19.6z"
    val Heart by icon("Heart") { line(HEART) }
    val HeartFilled by icon("HeartFilled") { solid(HEART, 1.2f) }
    val HeartOff by icon("HeartOff") { line(HEART); line("M4.4,3.8 L19.6,20.2") }
    private const val STAR = "M12,4.4 L14.3,9.2 L19.6,9.9 L15.7,13.5 L16.7,18.7 L12,16.2 L7.3,18.7 L8.3,13.5 L4.4,9.9 L9.7,9.2z"
    val Star by icon("Star") { line(STAR) }
    val StarFilled by icon("StarFilled") { solid(STAR, 1.2f) }
    val StarOff by icon("StarOff") { line(STAR); line("M4.4,3.8 L19.6,20.2") }
    val Note by icon("Note") {
        line("M9.4,17.2V6.2L18.6,4.4V15.2")
        dot(7.2f, 17.2f, 2.5f)
        dot(16.4f, 15.2f, 2.5f)
    }
    val Album by icon("Album") {
        line("M6.4,8.4h11.2a1.8,1.8 0 0 1 1.8,1.8v7.6a1.8,1.8 0 0 1 -1.8,1.8H6.4a1.8,1.8 0 0 1 -1.8,-1.8v-7.6a1.8,1.8 0 0 1 1.8,-1.8z M6.6,5.6h10.8")
    }
    val Artist by icon("Artist") { line(circle(12f, 8.4f, 3.6f) + "M4.8,19.6c0.7,-3.6 3.4,-5.4 7.2,-5.4s6.5,1.8 7.2,5.4") }
    val Lyrics by icon("Lyrics") {
        line("M12.6,7h7.4 M12.6,11h7.4 M4,15h16 M4,19h11")
        solid("M4.2,8.6c0,-1.6 0.9,-2.9 2.6,-3.4l0.3,0.8c-0.8,0.3 -1.2,0.8 -1.3,1.4c0.9,0 1.4,0.6 1.4,1.4c0,0.9 -0.6,1.5 -1.5,1.5C4.8,10.3 4.2,9.7 4.2,8.6z M7.8,8.6c0,-1.6 0.9,-2.9 2.6,-3.4l0.3,0.8c-0.8,0.3 -1.2,0.8 -1.3,1.4c0.9,0 1.4,0.6 1.4,1.4c0,0.9 -0.6,1.5 -1.5,1.5C8.4,10.3 7.8,9.7 7.8,8.6z")
    }
    val Queue by icon("Queue") {
        line("M9,6.6h11 M9,12h11 M9,17.4h11")
        dot(4.9f, 6.6f, 1.15f)
        dot(4.9f, 12f, 1.15f)
        dot(4.9f, 17.4f, 1.15f)
    }
    val PlayNext by icon("PlayNext") {
        line("M11,6.6h9 M4,12h16 M4,17.4h16")
        line("M4,6.6h4 M6.2,4.4 L8.4,6.6 L6.2,8.8")
    }
    val PlayLast by icon("PlayLast") {
        line("M4,6.6h16 M4,12h16 M11,17.4h9")
        line("M4,17.4h4 M6.2,15.2 L8.4,17.4 L6.2,19.6")
    }
    val AddTo by icon("AddTo") { line("M4,6.6h16 M4,12h9 M4,17.4h7 M17.4,12.6v7.6 M13.6,16.4h7.6") }

    // Moving about
    val ChevronDown by icon("ChevronDown") { line("M5.6,9.2 L12,15.4 L18.4,9.2", 1.9f) }
    val ChevronRight by icon("ChevronRight") { line("M9.2,5.6 L15.4,12 L9.2,18.4", 1.9f) }
    val ChevronLeft by icon("ChevronLeft") { line("M14.8,5.6 L8.6,12 L14.8,18.4", 1.9f) }
    val Close by icon("Close") { line("M6.4,6.4 L17.6,17.6 M17.6,6.4 L6.4,17.6", 1.9f) }
    val Search by icon("Search") { line(circle(10.6f, 10.6f, 5.9f) + "M15,15 L20,20") }
    val More by icon("More") {
        dot(5.6f, 12f, 1.5f)
        dot(12f, 12f, 1.5f)
        dot(18.4f, 12f, 1.5f)
    }
    val Plus by icon("Plus") { line("M12,5v14 M5,12h14", 1.9f) }
    val Check by icon("Check") { line("M5.2,12.8 L10,17.4 L19,7", 2.1f) }
    val Circle by icon("Circle") { line(circle(12f, 12f, 8.6f)) }
    val CheckCircle by icon("CheckCircle") {
        line(circle(12f, 12f, 8.6f))
        line("M8.2,12.4 L11,15.1 L16,9.4")
    }
    val Gear by icon("Gear") {
        val teeth = 8
        val points = (0 until teeth).flatMap { tooth ->
            listOf(-0.30 to 6.5, -0.17 to 8.9, 0.17 to 8.9, 0.30 to 6.5).map { (part, radius) ->
                val angle = 2 * PI * (tooth + part) / teeth
                "${(12 + radius * cos(angle)).toFloat()},${(12 + radius * sin(angle)).toFloat()}"
            }
        }
        line("M" + points.joinToString(" L") + "z", 1.5f)
        line(circle(12f, 12f, 2.9f), 1.5f)
    }
    val Sort by icon("Sort") { line("M8,19V5.4 M4.6,8.8 L8,5.2 L11.4,8.8 M16,5v13.6 M12.6,15.2 L16,18.8 L19.4,15.2") }
    val Grip by icon("Grip") { line("M5,8.4h14 M5,12h14 M5,15.6h14", 1.5f) }
    val Undo by icon("Undo") { line("M5,12a7,7 0 1 0 2.3,-5.2 M7.8,3.4 L7.2,7 L10.8,7.6") }
    val Trash by icon("Trash") { line("M4.8,7h14.4 M9.4,6.8V5.2c0,-0.7 0.5,-1.2 1.2,-1.2h2.8c0.7,0 1.2,0.5 1.2,1.2v1.6 M6.6,7.2l0.8,11.2c0.1,1 0.8,1.6 1.7,1.6h5.8c0.9,0 1.6,-0.6 1.7,-1.6l0.8,-11.2 M10.2,10.8v5.6 M13.8,10.8v5.6") }
    val Pencil by icon("Pencil") { line("M5,19l0.9,-3.9L16,5c0.8,-0.8 2,-0.8 2.8,0l0.2,0.2c0.8,0.8 0.8,2 0,2.8L8.9,18.1z M14.2,6.8l3,3") }

    // State
    val ToTop by icon("ToTop") { line("M5.4,4.6H18.6 M12,19.6V8.8 M6.8,13.6 L12,8.4 L17.2,13.6", 1.9f) }
    val ToEnd by icon("ToEnd") { line("M5.4,19.4H18.6 M12,4.4V15.2 M6.8,10.4 L12,15.6 L17.2,10.4", 1.9f) }
    val Download by icon("Download") { line(circle(12f, 12f, 8.6f) + "M12,7.8v8 M8.8,12.8 L12,16 L15.2,12.8") }
    val Downloaded by icon("Downloaded") {
        // The arrow is a hole in the disc.
        builder.addPath(
            addPathNodes(
                circle(12f, 12f, 9.2f) + "M11.1,7.6v6l-1.7,-1.7a0.9,0.9 0 0 0 -1.3,1.3l3.3,3.3a0.9,0.9 0 0 0 1.2,0l3.3,-3.3a0.9,0.9 0 0 0 -1.3,-1.3l-1.7,1.7v-6a0.9,0.9 0 0 0 -1.8,0z",
            ),
            fill = ink, pathFillType = androidx.compose.ui.graphics.PathFillType.EvenOdd,
        )
    }
    val Warning by icon("Warning") {
        line(circle(12f, 12f, 8.6f) + "M12,7.6v5.2")
        dot(12f, 16f, 1.1f)
    }
    val NoConnection by icon("NoConnection") {
        line("M4.2,10.2a12,12 0 0 1 4,-2.6 M12,6.7a12,12 0 0 1 7.8,3.5 M7.2,13.4a7.4,7.4 0 0 1 3.4,-1.9 M14.6,12a7.4,7.4 0 0 1 2.2,1.4 M4.6,4 L19.4,20")
        dot(12f, 17.4f, 1.5f)
    }
    val Wifi by icon("Wifi") {
        line("M4.2,10.2a12,12 0 0 1 15.6,0 M7.2,13.6a7.4,7.4 0 0 1 9.6,0")
        dot(12f, 17.4f, 1.5f)
    }
    val Airplane by icon("Airplane") {
        line("M12,3.6c0.9,0 1.4,1 1.4,2.2v3.4l6.6,4v1.8l-6.6,-2v3.8l2,1.6v1.4l-3.4,-1l-3.4,1v-1.4l2,-1.6V13l-6.6,2v-1.8l6.6,-4V5.8C10.6,4.6 11.1,3.6 12,3.6z", 1.5f)
    }
    val Moon by icon("Moon") { line("M19.2,14.4A7.8,7.8 0 0 1 9.6,4.8a7.8,7.8 0 1 0 9.6,9.6z") }
    /** Two notes that are brought side by side. */
    val Align by icon("Align") { line("M4,7h9 M4,12h6 M4,17h9 M17.4,6.4v11.2 M14.8,9 L17.4,6.2 L20,9 M14.8,15 L17.4,17.8 L20,15") }
    val Device by icon("Device") { line("M8.4,3.8h7.2a1.6,1.6 0 0 1 1.6,1.6v13.2a1.6,1.6 0 0 1 -1.6,1.6H8.4a1.6,1.6 0 0 1 -1.6,-1.6V5.4a1.6,1.6 0 0 1 1.6,-1.6z M10.8,17.4h2.4") }
    val Computer by icon("Computer") { line("M5.4,5.4h13.2a1.4,1.4 0 0 1 1.4,1.4v7.6a1.4,1.4 0 0 1 -1.4,1.4H5.4a1.4,1.4 0 0 1 -1.4,-1.4V6.8a1.4,1.4 0 0 1 1.4,-1.4z M9,19h6") }
}
