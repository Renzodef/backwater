package app.backwater.player

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.backwater.audio.AudioEngine
import app.backwater.audio.PlaybackProblem
import app.backwater.audio.Track
import app.backwater.core.Lyrics
import app.backwater.core.PlayQueue
import app.backwater.core.QueueItem
import app.backwater.core.RepeatMode
import app.backwater.core.Song
import kotlin.math.max
import kotlin.math.min
import kotlin.time.Clock
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.Instant
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

sealed interface LyricsState {
    data object Loading : LyricsState
    data object Missing : LyricsState
    data class Loaded(val lyrics: Lyrics) : LyricsState
}

sealed interface SleepTimer {
    data class At(val time: Instant) : SleepTimer
    data object EndOfSong : SleepTimer
}

enum class PlayerNotice { NotOnDevice, NoConnection, Failed, NoOutput }

@Serializable
data class PlayerSnapshot(val queue: PlayQueue = PlayQueue(), val position: Double = 0.0)

/** What the player asks the rest of the app. */
interface PlayerHost {
    /** Null when the song cannot be played now, because it is not on the device and the server is out of reach. */
    fun track(item: QueueItem, inAlbum: Boolean): Track?
    /** The file of this song could not be read. True when there is another one to try. */
    fun findOtherSource(song: Song): Boolean
    /** False when a song without a source stays without one, because the user wants to be offline. */
    val canReturn: Boolean
    /** Finds out whether the server answers, and at which address. */
    suspend fun findServer(): Boolean
    /** The words, and then better ones if there are any. */
    fun lyrics(song: Song): Flow<Lyrics?>
    fun lyricsOffset(song: Song): Double
    fun report(song: Song, isSubmission: Boolean)
    /** Called every few seconds while music plays. */
    fun fetchAhead(queue: PlayQueue)
    fun keep(snapshot: PlayerSnapshot)
    fun queueChanged()
}

/** The queue and what is heard of it. The same on every system, the sound itself comes from the [AudioEngine]. */
class Player(
    private val engine: AudioEngine,
    private val scope: CoroutineScope,
    private val host: PlayerHost,
    private val time: TimeSource = TimeSource.Monotonic,
    private val clock: Clock = Clock.System,
) : AudioEngine.Listener {
    var queue by mutableStateOf(PlayQueue())
        private set
    /** Music is playing, or will as soon as it arrives. */
    var isPlaying by mutableStateOf(false)
        private set
    var isWaiting by mutableStateOf(false)
        private set
    /** The music goes on by itself as soon as the server answers. */
    var isWaitingForConnection by mutableStateOf(false)
        private set
    var position by mutableDoubleStateOf(0.0)
        private set
    var duration by mutableDoubleStateOf(0.0)
        private set
    var lyrics by mutableStateOf<LyricsState>(LyricsState.Missing)
        private set
    var lyricIndex by mutableStateOf<Int?>(null)
        private set
    var notice by mutableStateOf<PlayerNotice?>(null)
        private set
    var sleepTimer by mutableStateOf<SleepTimer?>(null)
        private set

    /** For the controls of the system: called when the song, the queue or the state is another one. */
    var onChange: () -> Unit = {}

    val currentSong: Song? get() = queue.current?.song
    /** False for a song that is shown but has not been started, such as the one of the last time. */
    val isLoaded: Boolean get() = loadedItem != null && loadedItem == queue.current?.id
    val progress: Double get() = if (duration > 0) (position / duration).coerceIn(0.0, 1.0) else 0.0

    private var ticker: Job? = null
    private var lyricsJob: Job? = null
    private var waiting: Job? = null
    /** The item whose sound the engine has. Another one is only started when the user presses play. */
    private var loadedItem: String? = null
    /** The item that [listened] belongs to. It stays the same when a song is loaded again after a problem. */
    private var countedItem: String? = null
    private var listened = 0.0
    private var isSubmitted = false
    private var failures = 0
    /** The item that already got a second chance. */
    private var retriedItem: String? = null
    private var lastKeep: TimeMark = time.markNow()
    private var lastFetchAhead: TimeMark = time.markNow()

    init {
        engine.listener = this
    }

    // Queue

    fun play(songs: List<Song>, startAt: Int? = null, shuffled: Boolean = false, position: Double = 0.0) {
        if (songs.isEmpty()) return
        queue = queue.replacedWith(songs, startAt, shuffled)
        startByCommand(position)
    }

    /** Makes this the queue. The music starts when someone presses play. */
    fun prepare(songs: List<Song>, startAt: Int? = null, shuffled: Boolean = false) {
        if (songs.isEmpty()) return
        stopWaiting()
        engine.stop()
        ticker?.cancel()
        queue = queue.replacedWith(songs, startAt, shuffled)
        loadedItem = null
        isPlaying = false
        isWaiting = false
        position = 0.0
        duration = currentSong?.duration?.toDouble() ?: 0.0
        notice = null
        songChanged()
        host.queueChanged()
    }

    fun playNext(songs: List<Song>) = add(songs) { it.playingNext(songs) }

    fun playLast(songs: List<Song>) = add(songs) { it.playingLast(songs) }

    private fun add(songs: List<Song>, change: (PlayQueue) -> PlayQueue) {
        if (songs.isEmpty()) return
        val wasEmpty = queue.isEmpty
        queue = change(queue)
        if (wasEmpty) startByCommand() else queueEdited()
    }

    fun jump(id: String) {
        queue = queue.jumpedTo(id)
        startByCommand()
    }

    fun remove(ids: Set<String>) {
        val losesCurrent = queue.current?.id in ids
        queue = queue.without(ids)
        when {
            queue.isEmpty -> stop()
            losesCurrent -> start(isPlaying)
            else -> queueEdited()
        }
    }

    /** Both places count from the song after the current one. */
    fun moveUpNext(from: Int, to: Int) {
        queue = queue.movedUpNext(from, to)
        queueEdited()
    }

    fun moveUpNext(ids: Set<String>, toEnd: Boolean) {
        queue = queue.movedUpNext(ids, toEnd)
        queueEdited()
    }

    fun clearUpNext() {
        queue = queue.withoutUpNext()
        queueEdited()
    }

    fun setShuffled(shuffled: Boolean) {
        queue = queue.shuffled(shuffled)
        queueEdited()
    }

    fun setRepeat(mode: RepeatMode) {
        queue = queue.repeating(mode)
        queueEdited()
    }

    private fun queueEdited() {
        handOverNext()
        keep(isForced = true)
        host.queueChanged()
        onChange()
    }

    // Transport

    fun toggle() = if (isPlaying) pause() else resume()

    fun resume() {
        val current = queue.current ?: return
        failures = 0
        retriedItem = null
        dropExpiredTimer()
        if (loadedItem != current.id) {
            start(true, position)
        } else {
            isPlaying = true
            engine.setFade(1f)
            engine.resume()
            tick()
            onChange()
        }
    }

    fun pause() {
        stopWaiting()
        isPlaying = false
        isWaiting = false
        engine.pause()
        ticker?.cancel()
        if (loadedItem != null) position = engine.position
        keep(isForced = true)
        host.queueChanged()
        onChange()
    }

    fun next() {
        queue = queue.advanced() ?: return
        startByCommand()
    }

    fun previous() {
        if (position > 3 || (queue.history.isEmpty() && queue.repeatMode != RepeatMode.All)) {
            seek(0.0)
        } else {
            queue = queue.back()
            startByCommand()
        }
    }

    fun seek(to: Double) {
        val target = to.coerceIn(0.0, max(duration - 0.5, 0.0))
        position = target
        updateLyricIndex()
        if (loadedItem != null) engine.seek(target)
        keep(isForced = true)
        onChange()
    }

    /** Jumps to a line of the lyrics, taking the user's correction into account. */
    fun seekToLyric(start: Double) = seek(start - lyricsOffset())

    fun stop() {
        stopWaiting()
        setTimer(null)
        engine.stop()
        ticker?.cancel()
        lyricsJob?.cancel()
        queue = PlayQueue(repeatMode = queue.repeatMode)
        loadedItem = null
        countedItem = null
        isPlaying = false
        isWaiting = false
        position = 0.0
        duration = 0.0
        lyrics = LyricsState.Missing
        lyricIndex = null
        keep(isForced = true)
        onChange()
    }

    /** Shows the queue of the last time. Nothing is loaded until the user presses play. */
    fun restore(snapshot: PlayerSnapshot) {
        if (!queue.isEmpty || snapshot.queue.isEmpty) return
        queue = snapshot.queue
        position = snapshot.position
        duration = currentSong?.duration?.toDouble() ?: 0.0
        loadLyrics()
        onChange()
    }

    fun clearNotice() {
        notice = null
    }

    // Starting songs

    private fun startByCommand(position: Double = 0.0) {
        failures = 0
        retriedItem = null
        dropExpiredTimer()
        start(true, position)
        host.queueChanged()
    }

    private fun track(item: QueueItem): Track? = host.track(item, queue.isPlayingAlbum)

    private val nextTrack: Track? get() = if (sleepTimer == SleepTimer.EndOfSong) null else queue.nextAutomatic?.let(::track)

    private fun start(plays: Boolean, from: Double = 0.0) {
        stopWaiting()
        val current = queue.current ?: return
        val track = track(current)
        position = from
        duration = current.song.duration?.toDouble() ?: 0.0
        notice = null
        if (track == null) {
            engine.stop()
            loadedItem = null
            isPlaying = plays && host.canReturn
            if (isPlaying) waitForConnection() else notice = PlayerNotice.NotOnDevice
        } else {
            loadedItem = current.id
            isPlaying = plays
            engine.setFade(1f)
            engine.play(track, nextTrack, from, plays)
        }
        if (countedItem != current.id || from == 0.0) songChanged() else onChange()
        if (isPlaying) tick() else ticker?.cancel()
    }

    /** Something about the next song may be different: which one it is, where it is, or how loud. */
    fun handOverNext() {
        if (loadedItem != null && loadedItem == queue.current?.id) engine.setNext(nextTrack)
    }

    /** Even volume was turned on or off. */
    fun updateVolume() {
        queue.current?.let { item -> track(item)?.let { engine.setTrackVolume(item.id, it.volume) } }
        handOverNext()
    }

    private fun songChanged() {
        countedItem = queue.current?.id
        listened = 0.0
        isSubmitted = false
        lyricIndex = null
        currentSong?.let { if (isPlaying) host.report(it, isSubmission = false) }
        loadLyrics()
        keep(isForced = true)
        onChange()
    }

    // What the engine says

    override fun onAdvanced(itemId: String) {
        submitIfNeeded(isOver = true)
        val next = queue.advanced(automatic = true)
        queue = if (next?.current?.id == itemId) next else queue.jumpedTo(itemId)
        failures = 0
        loadedItem = itemId
        position = 0.0
        duration = currentSong?.duration?.toDouble() ?: 0.0
        songChanged()
        handOverNext()
        host.queueChanged()
    }

    override fun onEnded() {
        submitIfNeeded(isOver = true)
        loadedItem = null
        ticker?.cancel()
        val stopsHere = sleepTimer == SleepTimer.EndOfSong
        if (stopsHere) sleepTimer = null
        val next = queue.advanced(automatic = true)
        if (next == null || stopsHere) {
            isPlaying = false
            isWaiting = false
            if (next != null) queue = next
            position = 0.0
            duration = currentSong?.duration?.toDouble() ?: 0.0
            if (next != null) songChanged()
            keep(isForced = true)
            onChange()
        } else {
            // The next song was not ready in time.
            queue = next
            start(true)
        }
    }

    override fun onProblem(itemId: String, problem: PlaybackProblem) {
        val item = queue.current ?: return
        if (itemId != item.id) {
            // The song after this one. The engine tells it when this one is over.
            val next = queue.nextAutomatic?.takeIf { it.id == itemId } ?: return
            submitIfNeeded(isOver = true)
            queue = queue.jumpedTo(next.id)
            position = 0.0
            duration = next.song.duration?.toDouble() ?: 0.0
            songChanged()
        }
        val current = queue.current ?: return
        loadedItem = null
        when (problem) {
            PlaybackProblem.NoOutput -> {
                pause()
                notice = PlayerNotice.NoOutput
            }
            PlaybackProblem.Connection -> if (host.canReturn && isPlaying) waitForConnection() else fail()
            PlaybackProblem.Unreadable -> if (retriedItem != current.id && host.findOtherSource(current.song)) {
                retriedItem = current.id
                start(isPlaying, position)
            } else {
                fail()
            }
        }
    }

    override fun onPlayingChanged(isPlaying: Boolean) {
        if (isPlaying == this.isPlaying) return
        this.isPlaying = isPlaying
        if (isPlaying) tick() else ticker?.cancel()
        keep(isForced = true)
        onChange()
    }

    private fun fail() {
        failures++
        val next = queue.advanced()
        if (failures < 3 && next != null) {
            queue = next
            start(isPlaying)
        } else {
            pause()
        }
        notice = PlayerNotice.Failed
    }

    /**
     * Asks for the server again and again, and goes on from the same place when it answers. When that takes
     * long and a later song of the queue is on the device, that one plays instead of silence.
     */
    private fun waitForConnection() {
        val current = queue.current ?: return
        stopWaiting()
        isWaitingForConnection = true
        isWaiting = true
        notice = PlayerNotice.NoConnection
        onChange()
        waiting = scope.launch {
            val start = time.markNow()
            var pause = 2.seconds
            while (isActive) {
                if (host.findServer() && track(current) != null) {
                    waiting = null
                    start(true, position)
                    return@launch
                }
                if (start.elapsedNow() >= PATIENCE) {
                    val next = queue.upNext.firstOrNull { track(it)?.file != null }
                    if (next != null) {
                        waiting = null
                        queue = queue.jumpedTo(next.id)
                        start(true)
                        return@launch
                    }
                }
                delay(pause)
                pause = minOf(pause * 1.5, 20.seconds)
            }
        }
    }

    private fun stopWaiting() {
        waiting?.cancel()
        waiting = null
        if (isWaitingForConnection) isWaiting = false
        isWaitingForConnection = false
        if (notice == PlayerNotice.NoConnection) notice = null
    }

    /** The network is another one, or a file arrived. */
    fun sourcesChanged() {
        if (waiting != null) waitForConnection() else handOverNext()
    }

    // While it plays

    private fun tick() {
        ticker?.cancel()
        ticker = scope.launch {
            var last = position
            while (isActive) {
                if (loadedItem != null && waiting == null) {
                    position = engine.position
                    engine.duration?.let { if (it > 0) duration = it }
                    isWaiting = engine.isWaiting
                    val step = position - last
                    if (step > 0 && step < 2) listened += step
                    last = position
                    updateLyricIndex()
                    submitIfNeeded(isOver = false)
                    keep(isForced = false)
                    if (position > 5 && !isWaiting && lastFetchAhead.elapsedNow() > 5.seconds) {
                        lastFetchAhead = time.markNow()
                        host.fetchAhead(queue)
                    }
                }
                checkTimer()
                // A line that starts before the next look comes at its own moment.
                val line = (lyrics as? LyricsState.Loaded)?.lyrics?.wait(position + LYRICS_LEAD + lyricsOffset())
                delay(if (line != null && line > 0) min(TICK.inWholeMilliseconds, (line * 1000).toLong() + 5).milliseconds else TICK)
            }
        }
    }

    private fun submitIfNeeded(isOver: Boolean) {
        val song = currentSong ?: return
        if (isSubmitted) return
        val threshold = min(240.0, max(duration / 2, 15.0))
        if (if (isOver) listened >= 15 || (duration < 30 && listened > duration / 2) else listened >= threshold) {
            isSubmitted = true
            host.report(song, isSubmission = true)
        }
    }

    private fun keep(isForced: Boolean) {
        if (!isForced && lastKeep.elapsedNow() < 10.seconds) return
        lastKeep = time.markNow()
        host.keep(PlayerSnapshot(queue, position))
    }

    // Lyrics

    private fun lyricsOffset(): Double = currentSong?.let(host::lyricsOffset) ?: 0.0

    /** A line comes up a little early, so it is there when it is sung. */
    fun updateLyricIndex() {
        lyricIndex = (lyrics as? LyricsState.Loaded)?.lyrics?.lineIndex(position + LYRICS_LEAD + lyricsOffset())
    }

    private fun loadLyrics() {
        lyricsJob?.cancel()
        val item = queue.current
        if (item == null) {
            lyrics = LyricsState.Missing
            return
        }
        lyrics = LyricsState.Loading
        lyricsJob = scope.launch {
            host.lyrics(item.song).collect { words ->
                if (queue.current?.id != item.id) return@collect
                lyrics = words?.let(LyricsState::Loaded) ?: LyricsState.Missing
                updateLyricIndex()
            }
        }
    }

    // Sleep timer

    fun setTimer(timer: SleepTimer?) {
        val changesNext = (sleepTimer == SleepTimer.EndOfSong) != (timer == SleepTimer.EndOfSong)
        sleepTimer = timer
        engine.setFade(1f)
        if (changesNext) handOverNext()
    }

    fun sleepAfter(wait: Duration) = setTimer(SleepTimer.At(clock.now() + wait))

    private fun checkTimer() {
        val end = (sleepTimer as? SleepTimer.At)?.time ?: return
        val left = end - clock.now()
        when {
            // The volume comes back when the music starts again, so nothing is heard after the fade.
            left <= Duration.ZERO -> {
                sleepTimer = null
                pause()
            }
            left < FADE -> engine.setFade((left / FADE).toFloat())
        }
    }

    /** A timer that ran out while the music was paused must not stop what the user starts next. */
    private fun dropExpiredTimer() {
        val end = (sleepTimer as? SleepTimer.At)?.time ?: return
        if (end <= clock.now()) sleepTimer = null
    }

    private companion object {
        val TICK = 250.milliseconds
        val FADE = 8.seconds
        /** Silence without a connection before a later song that is on the device plays instead. */
        val PATIENCE = 20.seconds
        const val LYRICS_LEAD = 0.15
    }
}
