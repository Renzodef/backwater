@file:androidx.annotation.OptIn(UnstableApi::class)

package app.backwater.android

import android.app.PendingIntent
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.media3.common.ForwardingSimpleBasePlayer
import androidx.media3.common.Player as SystemPlayer
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CacheBitmapLoader
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import app.backwater.app.CoverDetail
import app.backwater.audio.AndroidAudioEngine
import app.backwater.player.Player
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Keeps the music going without a screen, with the controls in the notification and on the lock screen. */
class PlaybackService : MediaSessionService() {
    private val app get() = application as BackwaterApplication
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        app.start()
        // The invented library has no sound that could be controlled.
        if (app.isDemo) return
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        app.model
        session = MediaSession.Builder(this, app.controls).setSessionActivity(open).setBitmapLoader(CacheBitmapLoader(Covers())).build()
        setMediaNotificationProvider(DefaultMediaNotificationProvider.Builder(this).build().apply { setSmallIcon(R.drawable.ic_notification) })
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onDestroy() {
        session?.release()
        session = null
        super.onDestroy()
    }

    /** The covers that the app has already, instead of asking the server again. */
    private inner class Covers : BitmapLoader {
        override fun supportsMimeType(mimeType: String) = mimeType.startsWith("image/")

        override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> =
            BitmapFactory.decodeByteArray(data, 0, data.size)?.let { Futures.immediateFuture(it) } ?: Futures.immediateFailedFuture(IOException("Not a picture"))

        override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> {
            val answer = SettableFuture.create<Bitmap>()
            app.scope.launch {
                val file = uri.lastPathSegment?.takeIf { uri.scheme == AndroidAudioEngine.COVER }?.let { app.model.covers.file(it, CoverDetail.Medium) }
                val picture = file?.let { withContext(Dispatchers.IO) { BitmapFactory.decodeFile(it.toString()) } }
                if (picture != null) answer.set(picture) else answer.setException(IOException("There is no cover"))
            }
            return answer
        }
    }
}

/**
 * ExoPlayer knows two songs, the app knows the whole queue. So what the system shows comes from ExoPlayer,
 * and what someone presses goes to the app.
 */
class SystemControls(player: SystemPlayer, private val app: Player) : ForwardingSimpleBasePlayer(player) {
    override fun getState(): State {
        val state = super.getState()
        val commands = state.availableCommands.buildUpon()
            .addAll(
                SystemPlayer.COMMAND_PLAY_PAUSE, SystemPlayer.COMMAND_SEEK_TO_NEXT, SystemPlayer.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                SystemPlayer.COMMAND_SEEK_TO_PREVIOUS, SystemPlayer.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            )
            .removeAll(
                SystemPlayer.COMMAND_SET_MEDIA_ITEM, SystemPlayer.COMMAND_CHANGE_MEDIA_ITEMS, SystemPlayer.COMMAND_SET_REPEAT_MODE,
                SystemPlayer.COMMAND_SET_SHUFFLE_MODE, SystemPlayer.COMMAND_SET_SPEED_AND_PITCH, SystemPlayer.COMMAND_SEEK_TO_MEDIA_ITEM,
            )
            .build()
        return state.buildUpon().setAvailableCommands(commands).build()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> = done { if (playWhenReady) app.resume() else app.pause() }

    override fun handleStop(): ListenableFuture<*> = done(app::pause)

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> = done {
        when (seekCommand) {
            SystemPlayer.COMMAND_SEEK_TO_NEXT, SystemPlayer.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> app.next()
            SystemPlayer.COMMAND_SEEK_TO_PREVIOUS, SystemPlayer.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> app.previous()
            else -> app.seek(positionMs / 1000.0)
        }
    }

    /** The session ends with its service, the player does not. */
    override fun handleRelease(): ListenableFuture<*> = done {}

    private fun done(action: () -> Unit): ListenableFuture<*> {
        action()
        return Futures.immediateVoidFuture()
    }
}
