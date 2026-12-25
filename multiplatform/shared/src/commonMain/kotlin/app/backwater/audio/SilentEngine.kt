package app.backwater.audio

import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.DurationUnit
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Keeps the time of a song without making a sound. For the invented library and for tests. */
class SilentEngine(private val scope: CoroutineScope, private val time: TimeSource = TimeSource.Monotonic) : AudioEngine {
    override var listener: AudioEngine.Listener? = null
    var current: Track? = null
        private set
    var next: Track? = null
        private set
    var equalizer = Equalizer()
        private set
    var fade = 1f
        private set

    private var base = 0.0
    private var since: TimeMark? = null
    private var clock: Job? = null

    override val position: Double get() = base + (since?.elapsedNow()?.toDouble(DurationUnit.SECONDS) ?: 0.0)
    override val duration: Double? get() = current?.song?.duration?.toDouble()
    override val isWaiting = false

    override fun play(track: Track, next: Track?, position: Double, isPlaying: Boolean) {
        current = track
        this.next = next
        base = position
        since = null
        if (isPlaying) resume() else pause()
    }

    override fun setNext(track: Track?) {
        next = track
    }

    override fun resume() {
        if (since == null) since = time.markNow()
        clock?.cancel()
        clock = scope.launch {
            while (isActive) {
                delay(50.milliseconds)
                val length = duration ?: continue
                if (position < length) continue
                val following = next
                current = following
                next = null
                base = 0.0
                if (following == null) {
                    since = null
                    listener?.onEnded()
                    return@launch
                }
                since = time.markNow()
                listener?.onAdvanced(following.itemId)
            }
        }
    }

    override fun pause() {
        base = position
        since = null
        clock?.cancel()
    }

    override fun seek(position: Double) {
        base = position
        if (since != null) since = time.markNow()
    }

    override fun stop() {
        pause()
        current = null
        next = null
        base = 0.0
    }

    override fun setEqualizer(equalizer: Equalizer) {
        this.equalizer = equalizer
    }

    override fun setFade(level: Float) {
        fade = level
    }

    override fun setTrackVolume(itemId: String, volume: Float) {
        if (current?.itemId == itemId) current = current?.copy(volume = volume)
        if (next?.itemId == itemId) next = next?.copy(volume = volume)
    }

    override fun release() = stop()
}
