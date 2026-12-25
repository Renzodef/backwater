@file:androidx.annotation.OptIn(UnstableApi::class)

package app.backwater.android

import android.net.Uri
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player as SystemPlayer
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import app.backwater.core.PlayQueue
import app.backwater.core.QueueItem
import app.backwater.player.Player
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/**
 * The player as the system sees it: the notification, a headset, a watch or a car. It shows the queue of the app,
 * because ExoPlayer only knows two songs of it, and what someone presses goes to the app.
 */
class SystemControls(private val sound: SystemPlayer, private val app: Player, private val address: (coverId: String) -> Uri) : SimpleBasePlayer(Looper.getMainLooper()) {
    /** The part of the queue around the current song. A queue can have thousands of songs, and each program gets a copy. */
    private class Shown(val queue: PlayQueue, val duration: Double, val first: Int, val items: List<MediaItemData>)

    private var shown = Shown(PlayQueue(), 0.0, 0, emptyList())
    /** Until something plays there is nothing to control, so opening the app does not bring a notification. */
    private var hasPlayed = false

    init {
        sound.addListener(object : SystemPlayer.Listener {
            override fun onEvents(player: SystemPlayer, events: SystemPlayer.Events) = refresh()
        })
    }

    fun refresh() = invalidateState()

    /** What the queue has now, in the words of the system. */
    val items: List<MediaItem> get() = window().items.map { it.mediaItem }
    val index: Int get() = (app.queue.currentIndex ?: 0) - window().first

    private fun window(): Shown {
        val queue = app.queue
        if (queue === shown.queue && app.duration == shown.duration) return shown
        val current = queue.currentIndex ?: 0
        val first = (current - BEFORE).coerceAtLeast(0)
        shown = Shown(queue, app.duration, first, queue.items.subList(first, minOf(queue.items.size, current + AFTER + 1)).mapIndexed { place, item ->
            data(item, if (first + place == current && app.duration > 0) app.duration else item.song.duration?.toDouble())
        })
        return shown
    }

    private fun data(item: QueueItem, seconds: Double?): MediaItemData {
        val song = item.song
        val metadata = MediaMetadata.Builder().setTitle(song.title).setArtist(song.artist).setAlbumTitle(song.album)
            // Not the address on the server: other apps can read this, and that one opens the account.
            .setArtworkUri(song.coverArt?.let(address))
            .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC).setIsPlayable(true).setIsBrowsable(false).build()
        return MediaItemData.Builder(item.id).setMediaItem(MediaItem.Builder().setMediaId(item.id).setMediaMetadata(metadata).build())
            .setDurationUs(seconds?.takeIf { it > 0 }?.let { (it * C.MICROS_PER_SECOND).toLong() } ?: C.TIME_UNSET).setIsSeekable(true).build()
    }

    override fun getState(): State {
        val window = window()
        val state = State.Builder().setAvailableCommands(COMMANDS).setAudioAttributes(sound.audioAttributes)
        if (window.items.isEmpty()) return state.setPlaybackState(SystemPlayer.STATE_IDLE).build()
        val isHeld = app.isLoaded && sound.playWhenReady && sound.playbackSuppressionReason != SystemPlayer.PLAYBACK_SUPPRESSION_REASON_NONE
        if (app.isPlaying) hasPlayed = true
        return state
            .setPlaylist(window.items)
            .setCurrentMediaItemIndex(index)
            // A phone call holds the music. It goes on afterwards, so for the system it has not stopped.
            .setPlayWhenReady(app.isPlaying || isHeld, SystemPlayer.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setPlaybackSuppressionReason(if (isHeld) sound.playbackSuppressionReason else SystemPlayer.PLAYBACK_SUPPRESSION_REASON_NONE)
            .setPlaybackState(
                when {
                    app.isPlaying && (!app.isLoaded || sound.playbackState != SystemPlayer.STATE_READY) -> SystemPlayer.STATE_BUFFERING
                    app.isPlaying || hasPlayed -> SystemPlayer.STATE_READY
                    else -> SystemPlayer.STATE_IDLE
                },
            )
            .setContentPositionMs(if (app.isLoaded) sound.currentPosition else (app.position * 1000).toLong())
            .build()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> = done { if (playWhenReady) app.resume() else app.pause() }

    /** The app loads a song when it starts. */
    override fun handlePrepare(): ListenableFuture<*> = done {}

    override fun handleStop(): ListenableFuture<*> = done(app::pause)

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> = done {
        val seconds = if (positionMs == C.TIME_UNSET) 0.0 else positionMs / 1000.0
        when (seekCommand) {
            SystemPlayer.COMMAND_SEEK_TO_NEXT, SystemPlayer.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> app.next()
            SystemPlayer.COMMAND_SEEK_TO_PREVIOUS, SystemPlayer.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> app.previous()
            SystemPlayer.COMMAND_SEEK_TO_MEDIA_ITEM -> {
                val id = shown.items.getOrNull(mediaItemIndex)?.uid as? String ?: return@done
                if (id != app.queue.current?.id) app.jump(id)
                if (seconds > 0 || id == app.queue.current?.id) app.seek(seconds)
            }
            else -> app.seek(seconds)
        }
    }

    /** The service has given these songs to the app already, before the session hands them over. */
    override fun handleSetMediaItems(mediaItems: List<MediaItem>, startIndex: Int, startPositionMs: Long): ListenableFuture<*> = done {}

    /** The session ends with its service, the player does not. */
    override fun handleRelease(): ListenableFuture<*> = done {}

    private fun done(action: () -> Unit): ListenableFuture<*> {
        action()
        return Futures.immediateVoidFuture()
    }

    private companion object {
        const val BEFORE = 20
        const val AFTER = 100
        val COMMANDS: SystemPlayer.Commands = SystemPlayer.Commands.Builder().addAll(
            SystemPlayer.COMMAND_PLAY_PAUSE, SystemPlayer.COMMAND_PREPARE, SystemPlayer.COMMAND_STOP, SystemPlayer.COMMAND_RELEASE,
            SystemPlayer.COMMAND_SEEK_TO_DEFAULT_POSITION, SystemPlayer.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM, SystemPlayer.COMMAND_SEEK_TO_MEDIA_ITEM,
            SystemPlayer.COMMAND_SEEK_TO_NEXT, SystemPlayer.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM, SystemPlayer.COMMAND_SEEK_TO_PREVIOUS, SystemPlayer.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            SystemPlayer.COMMAND_GET_CURRENT_MEDIA_ITEM, SystemPlayer.COMMAND_GET_TIMELINE, SystemPlayer.COMMAND_GET_METADATA, SystemPlayer.COMMAND_GET_AUDIO_ATTRIBUTES,
            SystemPlayer.COMMAND_SET_MEDIA_ITEM, SystemPlayer.COMMAND_CHANGE_MEDIA_ITEMS,
        ).build()
    }
}
