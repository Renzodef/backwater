@file:androidx.annotation.OptIn(UnstableApi::class)

package app.backwater.audio

import android.content.Context
import android.net.Uri
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import java.io.File

/**
 * Plays with ExoPlayer. It only ever knows the song that plays and the one after it: the queue is the app's own.
 * ExoPlayer joins the two without a pause and skips the silence that MP3 and AAC files carry at their ends.
 */
class AndroidAudioEngine(context: Context, userAgent: String) : AudioEngine, Player.Listener {
    val sound = SoundProcessor()

    val player: ExoPlayer = ExoPlayer.Builder(context, SoundRenderers(context, sound))
        .setMediaSourceFactory(
            DefaultMediaSourceFactory(
                DefaultDataSource.Factory(context, DefaultHttpDataSource.Factory().setUserAgent(userAgent).setConnectTimeoutMs(12_000).setReadTimeoutMs(30_000)),
                // Music that the server converts on the way has no index and no length.
                DefaultExtractorsFactory().setConstantBitrateSeekingEnabled(true).setConstantBitrateSeekingAlwaysEnabled(true),
            ),
        )
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setWakeMode(C.WAKE_MODE_NETWORK)
        .build()

    override var listener: AudioEngine.Listener? = null

    init {
        player.addListener(this)
    }

    override val position: Double get() = player.currentPosition / 1000.0
    override val duration: Double? get() = player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.let { it / 1000.0 }
    override val isWaiting: Boolean get() = player.playbackState == Player.STATE_BUFFERING

    private fun item(track: Track): MediaItem = MediaItem.Builder()
        .setMediaId(track.itemId)
        .setUri(track.file?.let { Uri.fromFile(File(it)) } ?: Uri.parse(track.url.orEmpty()))
        .setMediaMetadata(
            MediaMetadata.Builder().setTitle(track.song.title).setArtist(track.song.artist).setAlbumTitle(track.song.album)
                // Not the address on the server: other apps can read this, and that one opens the account.
                .setArtworkUri(track.song.coverArt?.let { Uri.Builder().scheme(COVER).authority("song").appendPath(it).build() })
                .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC).setIsPlayable(true).setIsBrowsable(false).build(),
        )
        .build()

    override fun play(track: Track, next: Track?, position: Double, isPlaying: Boolean) {
        val tracks = listOfNotNull(track, next)
        sound.volumes.clear()
        for (each in tracks) sound.volumes[each.itemId] = each.volume
        player.setMediaItems(tracks.map(::item), 0, (position * 1000).toLong())
        player.playWhenReady = isPlaying
        player.prepare()
    }

    override fun setNext(track: Track?) {
        if (player.mediaItemCount == 0) return
        if (player.currentMediaItemIndex > 0) player.removeMediaItems(0, player.currentMediaItemIndex)
        val known = if (player.mediaItemCount > 1) player.getMediaItemAt(1) else null
        if (track != null) sound.volumes[track.itemId] = track.volume
        val wanted = track?.let(::item)
        // What is being read already stays, as long as it is the same.
        if (known != wanted) player.replaceMediaItems(1, player.mediaItemCount, listOfNotNull(wanted))
        val here = (0 until player.mediaItemCount).map { player.getMediaItemAt(it).mediaId }.toSet()
        sound.volumes.keys.retainAll(here)
    }

    override fun resume() = player.play()

    override fun pause() = player.pause()

    override fun seek(position: Double) = player.seekTo(0, (position * 1000).toLong())

    override fun stop() {
        player.stop()
        player.clearMediaItems()
    }

    override fun setEqualizer(equalizer: Equalizer) {
        sound.equalizer = equalizer
    }

    override fun setFade(level: Float) {
        player.volume = level
    }

    override fun setTrackVolume(itemId: String, volume: Float) {
        if (itemId in sound.volumes) sound.volumes[itemId] = volume
    }

    override fun release() = player.release()

    // What ExoPlayer says

    override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
        if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO && mediaItem != null) listener?.onAdvanced(mediaItem.mediaId)
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        if (playbackState == Player.STATE_ENDED && player.mediaItemCount > 0) listener?.onEnded()
    }

    override fun onTracksChanged(tracks: Tracks) {
        // Without this a file that the phone cannot decode would just be skipped in silence.
        if (tracks.isEmpty || tracks.isTypeSupported(C.TRACK_TYPE_AUDIO, true)) return
        val item = player.currentMediaItem ?: return
        player.stop()
        listener?.onProblem(item.mediaId, PlaybackProblem.Unreadable)
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        if (reason != Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) listener?.onPlayingChanged(playWhenReady)
    }

    /** A phone call holds the music, which goes on by itself afterwards. */
    override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) {
        if (player.playWhenReady) listener?.onPlayingChanged(playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE)
    }

    override fun onPlayerError(error: PlaybackException) {
        val songs = player.currentTimeline
        val place = (error as? ExoPlaybackException)?.mediaPeriodId?.let { songs.getIndexOfPeriod(it.periodUid) } ?: C.INDEX_UNSET
        val index = if (place == C.INDEX_UNSET) player.currentMediaItemIndex else songs.getPeriod(place, androidx.media3.common.Timeline.Period()).windowIndex
        val item = if (index < player.mediaItemCount) player.getMediaItemAt(index) else player.currentMediaItem ?: return
        listener?.onProblem(item.mediaId, problem(error))
    }

    private fun problem(error: PlaybackException): PlaybackProblem {
        val answer = generateSequence<Throwable>(error) { it.cause }.filterIsInstance<HttpDataSource.InvalidResponseCodeException>().firstOrNull()
        return when {
            answer != null -> if (answer.responseCode >= 500) PlaybackProblem.Connection else PlaybackProblem.Unreadable
            error.errorCode in CONNECTION -> PlaybackProblem.Connection
            else -> PlaybackProblem.Unreadable
        }
    }

    companion object {
        const val COVER = "backwater-cover"
        private val CONNECTION = setOf(
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED, PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
            PlaybackException.ERROR_CODE_IO_UNSPECIFIED, PlaybackException.ERROR_CODE_TIMEOUT,
        )
    }
}
