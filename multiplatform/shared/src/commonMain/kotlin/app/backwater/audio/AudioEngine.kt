package app.backwater.audio

import app.backwater.core.Song

/** One song of the queue as an engine needs it. */
data class Track(
    /** The place in the queue. The same song can be there twice. */
    val itemId: String,
    val song: Song,
    /** A file on the device, when there is one. */
    val file: String? = null,
    /** Where the server has it. */
    val url: String? = null,
    /** Between 0 and 1, for even volume. */
    val volume: Float = 1f,
    /** The server makes this file while it is sent, so its length is not known. */
    val isConverted: Boolean = false,
)

/** What went wrong with a song. Without a connection it can be tried again, a file that cannot be read cannot. */
enum class PlaybackProblem { Connection, Unreadable, NoOutput }

/**
 * Plays one song, and the next one right behind it without a pause.
 * It is used from the main thread, and answers there.
 */
interface AudioEngine {
    interface Listener {
        /** The engine went on to the next song by itself. */
        fun onAdvanced(itemId: String)
        fun onEnded()
        fun onProblem(itemId: String, problem: PlaybackProblem)
        /** Something else started or stopped the music, such as a phone call or a headset. */
        fun onPlayingChanged(isPlaying: Boolean)
    }

    var listener: Listener?

    /** Seconds since the start of the song. */
    val position: Double

    /** Known once the file was opened. */
    val duration: Double?

    /** It should play, but nothing has arrived yet. */
    val isWaiting: Boolean

    fun play(track: Track, next: Track?, position: Double, isPlaying: Boolean)
    fun setNext(track: Track?)
    fun resume()
    fun pause()
    fun seek(position: Double)
    fun stop()
    fun setEqualizer(equalizer: Equalizer)
    /** Lowers everything, for the sleep timer. */
    fun setFade(level: Float)
    /** Changes the volume of a song that was handed over already, when even volume is turned on or off. */
    fun setTrackVolume(itemId: String, volume: Float)
    fun release()
}
