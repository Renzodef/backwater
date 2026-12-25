package app.backwater.android

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Shader
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.core.graphics.ColorUtils
import app.backwater.app.CoverDetail
import app.backwater.app.isReadyForRequest
import app.backwater.ui.CoverColors
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** The cover of what plays, with a button to go on listening. */
class NowPlayingWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = draw(context)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = draw(context)

    /** The app may not be running, as after a restart of the phone. */
    private fun draw(context: Context) {
        val app = context.applicationContext as BackwaterApplication
        val answer = goAsync()
        app.start()
        app.scope.launch {
            try {
                withTimeoutOrNull(8.seconds) {
                    app.model.isReadyForRequest()
                    WidgetWriter(app).write()
                }
            } finally {
                answer.finish()
            }
        }
    }
}

/** Draws the widget again when the song or the button is another one. */
class WidgetWriter(private val app: BackwaterApplication) {
    private data class Shown(val title: String?, val artist: String?, val cover: String?, val isPlaying: Boolean)

    private val manager = AppWidgetManager.getInstance(app)
    private val name = ComponentName(app, NowPlayingWidget::class.java)
    private var last: Shown? = null
    private var job: Job? = null

    private val current: Shown get() = app.model.player.run { Shown(currentSong?.title, currentSong?.artist, currentSong?.coverArt, isPlaying) }

    fun refresh() {
        if (current == last) return
        job?.cancel()
        job = app.scope.launch {
            // A new song changes several things in a row.
            delay(80.milliseconds)
            write()
        }
    }

    suspend fun write() {
        val ids = manager.getAppWidgetIds(name)
        val shown = current
        last = shown
        if (ids.isEmpty()) return
        // The button changes at once, a cover may need a moment.
        val known = shown.cover?.let { app.model.covers.cached(it, CoverDetail.Medium) }
        if (known == null && shown.cover != null) for (id in ids) manager.updateAppWidget(id, views(app, id, shown, null))
        val picture = known ?: shown.cover?.let { app.model.covers.load(it, CoverDetail.Medium) }
        if (picture == null && shown.cover != null) return
        val cover = picture?.asAndroidBitmap()?.let { withContext(Dispatchers.Default) { square(it) } }
        for (id in ids) manager.updateAppWidget(id, views(app, id, shown, cover))
    }

    private fun views(context: Context, id: Int, shown: Shown, cover: Bitmap?): RemoteViews {
        val colors = cover?.let { CoverColors.of(it.asImageBitmap()) }
        val top = colors?.behindText(0)?.toArgb() ?: PAGE_TOP
        val bottom = colors?.behindText(3)?.toArgb() ?: PAGE_BOTTOM
        val foot = foot(bottom)
        val page = page(top, bottom)
        fun views(size: Size) = if (size.lines == 0) views(context, R.layout.widget_small, shown, cover, foot)
        else views(context, R.layout.widget_medium, shown, cover, page).apply {
            setInt(R.id.title, "setMaxLines", size.lines)
            // Only just high enough for the words and the buttons.
            if (size.lines == 1) setViewPadding(R.id.page, context.pixels(16), context.pixels(8), context.pixels(14), context.pixels(5))
        }
        // Android picks the one that is nearest to the size on the screen, but does not get larger than it.
        if (Build.VERSION.SDK_INT >= 31) return RemoteViews(SIZES.associate { SizeF(it.width, it.height) to views(it) })
        val options = manager.getAppWidgetOptions(id)
        val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) + 1f
        val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT) + 1f
        return views(SIZES.filter { it.width <= width && it.height <= height }.minByOrNull { hypot(width - it.width, height - it.height) } ?: SIZES.first())
    }

    private fun views(context: Context, layout: Int, shown: Shown, cover: Bitmap?, shade: Bitmap) = RemoteViews(context.packageName, layout).apply {
        if (cover != null) setImageViewBitmap(R.id.cover, cover)
        setViewVisibility(R.id.cover, if (cover != null) View.VISIBLE else View.GONE)
        setViewVisibility(R.id.waves, if (cover != null) View.GONE else View.VISIBLE)
        setImageViewBitmap(R.id.shade, shade)
        setTextViewText(R.id.title, shown.title ?: "Backwater")
        setTextViewText(R.id.artist, shown.artist.orEmpty())
        setViewVisibility(R.id.artist, if (shown.artist.isNullOrEmpty()) View.GONE else View.VISIBLE)
        setImageViewResource(R.id.play, if (shown.isPlaying) R.drawable.ic_pause else R.drawable.ic_play)
        setContentDescription(R.id.play, context.getString(if (shown.isPlaying) R.string.pause else R.string.play))
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        setOnClickPendingIntent(android.R.id.background, open)
        // Without an account there is nothing to play, so the button leads to the sign in.
        setOnClickPendingIntent(R.id.play, if (app.hasAccount) PlaybackService.button(context, PlaybackService.PLAY_OR_PAUSE) else open)
        if (layout == R.layout.widget_medium) {
            setViewVisibility(R.id.next, if (shown.title == null) View.GONE else View.VISIBLE)
            setOnClickPendingIntent(R.id.next, PlaybackService.button(context, PlaybackService.NEXT))
        }
    }

    /** Something wide has the cover beside the words, with this many lines for the title. Zero for words on the cover. */
    private class Size(val width: Float, val height: Float, val lines: Int)

    private companion object {
        val SIZES = listOf(Size(100f, 100f, 0), Size(215f, 100f, 1), Size(215f, 140f, 2), Size(215f, 200f, 0), Size(320f, 200f, 2), Size(320f, 300f, 0))
        /** The page without a cover, as on Apple devices. */
        const val PAGE_TOP = 0xFF1F3D3B.toInt()
        const val PAGE_BOTTOM = 0xFF0E0E0D.toInt()

        fun Context.pixels(size: Int) = (size * resources.displayMetrics.density).roundToInt()

        fun square(picture: Bitmap): Bitmap {
            val side = minOf(picture.width, picture.height)
            val size = minOf(side, 480)
            val from = Rect((picture.width - side) / 2, (picture.height - side) / 2, (picture.width + side) / 2, (picture.height + side) / 2)
            return Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).also { Canvas(it).drawBitmap(picture, from, Rect(0, 0, size, size), Paint(Paint.FILTER_BITMAP_FLAG)) }
        }

        fun draw(width: Int, height: Int, shader: Shader): Bitmap =
            Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { Canvas(it).drawPaint(Paint(Paint.DITHER_FLAG).apply { this.shader = shader }) }

        /** The words sit on the darkened foot of the cover. */
        fun foot(color: Int): Bitmap =
            draw(8, 256, LinearGradient(0f, 90f, 0f, 220f, ColorUtils.setAlphaComponent(color, 0), ColorUtils.setAlphaComponent(color, 235), Shader.TileMode.CLAMP))

        fun page(top: Int, bottom: Int): Bitmap = draw(128, 128, LinearGradient(0f, 0f, 128f, 128f, top, bottom, Shader.TileMode.CLAMP))
    }
}
