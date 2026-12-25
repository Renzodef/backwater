package app.backwater.audio

import java.io.IOException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CompletionException
import kotlin.concurrent.thread
import kotlin.math.max

/**
 * Decodes songs one after the other into a single output that is never closed in between. The last sample of
 * a song is followed by the first sample of the next one.
 */
class DesktopAudioEngine(
    private val openInput: (Track) -> MediaInput,
    private val openOutput: (Int) -> PcmOutput = LineOutput::open,
    /** Runs an answer on the main thread. */
    private val post: (() -> Unit) -> Unit,
) : AudioEngine {
    /** A song whose samples are being written, or were written and are still to be heard. */
    private class Part(var track: Track, val decoder: Decoder, val start: Long, val offset: Double)

    private class Start(val track: Track, val position: Double)

    override var listener: AudioEngine.Listener? = null

    // A plain object, because Kotlin has no wait and notify of its own.
    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
    private val lock = Object()

    // What was asked for. Guarded by the lock.
    private var start: Start? = null
    private var seek: Double? = null
    private var isStopping = false
    private var isReleased = false
    private var wantsSound = false
    private var next: Track? = null
    private var equalizer = Equalizer()
    private var fade = 1f
    private var isLevelNew = true

    // What is going on. Written by the sound thread, guarded by the lock.
    private var parts = listOf<Part>()
    private var written = 0L
    private var hasEnded = false
    private var isStarting = false
    /** The next song could not be opened. It is told when the current one has been heard to its end. */
    private var joinFailure: NextFailedException? = null
    private var output: PcmOutput? = null
    private var generation = 0
    /** Songs that are being opened, which can take long without a good connection. */
    private val opening = mutableSetOf<MediaInput>()

    // Only for the sound thread.
    private var filter: EqualizerFilter? = null
    private var isRunning = false
    private var prepared: Pair<Track, CompletableFuture<Decoder>>? = null
    private val chunk = FloatArray(CHUNK * 2)

    private val worker = thread(isDaemon = true, name = "Backwater sound", priority = Thread.MAX_PRIORITY) { run() }

    override val position: Double
        get() = synchronized(lock) {
            start?.let { return it.position }
            seek?.let { return it }
            val part = parts.firstOrNull() ?: return 0.0
            return part.offset + max(0L, heard() - part.start).toDouble() / (output?.rate ?: 44_100)
        }

    override val duration: Double?
        get() = synchronized(lock) { if (start == null) parts.firstOrNull()?.decoder?.duration else null }

    override val isWaiting: Boolean
        get() = synchronized(lock) { wantsSound && !hasEnded && (isStarting || start != null || (parts.isNotEmpty() && (output?.pending ?: 0) == 0)) }

    private fun heard(): Long = written - (output?.pending ?: 0)

    private inline fun ask(change: () -> Unit) = synchronized(lock) {
        change()
        lock.notifyAll()
    }

    override fun play(track: Track, next: Track?, position: Double, isPlaying: Boolean) = ask {
        generation++
        start = Start(track, position)
        seek = null
        isStopping = false
        this.next = next
        wantsSound = isPlaying
        interrupt()
    }

    override fun setNext(track: Track?) = ask {
        val ahead = parts.getOrNull(1)
        if (ahead != null && ahead.track.itemId != track?.itemId) {
            // The other song was written already, a moment before it can be heard. Take it back.
            val current = parts.first()
            generation++
            start = Start(current.track, current.offset + max(0L, heard() - current.start).toDouble() / (output?.rate ?: 44_100))
            next = track
        } else if (ahead == null) {
            next = track
        }
    }

    override fun resume() = ask { wantsSound = true }
    override fun pause() = ask { wantsSound = false }

    override fun seek(position: Double) = ask {
        if (start != null) {
            start = Start(start!!.track, position)
        } else if (parts.isNotEmpty()) {
            seek = position
            interrupt()
        }
    }

    override fun stop() = ask {
        generation++
        start = null
        seek = null
        next = null
        wantsSound = false
        isStopping = true
        interrupt()
    }

    private fun interrupt() {
        parts.forEach { it.decoder.interrupt() }
        opening.forEach { it.interrupt() }
    }

    override fun setEqualizer(equalizer: Equalizer) = ask {
        this.equalizer = equalizer
        isLevelNew = true
    }

    override fun setFade(level: Float) = ask {
        fade = level
        isLevelNew = true
    }

    override fun setTrackVolume(itemId: String, volume: Float) = ask {
        parts.filter { it.track.itemId == itemId }.forEach { it.track = it.track.copy(volume = volume) }
        next = next?.let { if (it.itemId == itemId) it.copy(volume = volume) else it }
        isLevelNew = true
    }

    override fun release() {
        stop()
        ask { isReleased = true }
        worker.join(2000)
    }

    // The sound thread

    private fun run() {
        try {
            while (true) if (!turn()) return
        } finally {
            synchronized(lock) { parts.forEach { it.decoder.close() } }
            forgetPrepared()
            output?.close()
        }
    }

    private fun turn(): Boolean {
        var begin: Start? = null
        var jump: Double? = null
        val stops: Boolean
        val sounds: Boolean
        synchronized(lock) {
            while (!isReleased && !hasWork()) lock.wait(if (parts.isEmpty() || !wantsSound) 500 else 8)
            if (isReleased) return false
            stops = isStopping
            isStopping = false
            begin = start
            jump = seek
            if (begin != null) isStarting = true
            sounds = wantsSound
        }
        try {
            when {
                stops -> clear()
                begin != null -> begin(begin)
                jump != null -> jump(jump)
            }
            run(sounds)
            if (sounds) pump()
        } catch (error: Exception) {
            if (error !is IOException && error !is NoOutputException && error !is RuntimeException) throw error
            fail(error, begin)
        } catch (error: LinkageError) {
            // The libraries that read music are missing or not made for this system.
            fail(UnreadableException(error.toString()), begin)
        }
        report()
        return true
    }

    private fun hasWork(): Boolean {
        if (start != null || seek != null || isStopping || wantsSound != isRunning) return true
        if (!wantsSound || parts.isEmpty()) return false
        // There is something to report, or there is room for more sound.
        return hasEnded.not() && (output?.room ?: 0) >= CHUNK || parts.size > 1 || (hasEnded && (output?.pending ?: 0) == 0)
    }

    private fun run(sounds: Boolean) {
        if (sounds == isRunning) return
        isRunning = sounds
        if (sounds) output?.start() else output?.stop()
    }

    private fun clear() {
        output?.stop()
        output?.flush()
        isRunning = false
        forgetPrepared()
        val old = synchronized(lock) {
            val old = parts
            parts = emptyList()
            written = 0
            hasEnded = false
            joinFailure = null
            old
        }
        old.forEach { it.decoder.close() }
    }

    private fun begin(wanted: Start) {
        clear()
        val decoder = open(wanted.track, null) { start === wanted }
        try {
            if (wanted.position > 0) decoder.seek(wanted.position)
            if (output?.rate != decoder.rate) {
                output?.close()
                output = null
                val opened = openOutput(decoder.rate)
                synchronized(lock) { output = opened }
                filter = EqualizerFilter(opened.rate, 2)
                synchronized(lock) { filter?.set(equalizer, immediately = true) }
            }
        } catch (error: Exception) {
            decoder.close()
            throw error
        }
        val rate = output!!.rate
        val used = if (rate == decoder.rate) decoder else {
            decoder.close()
            open(wanted.track, rate) { start === wanted }.also { if (wanted.position > 0) it.seek(wanted.position) }
        }
        filter?.reset()
        filter?.setVolume(wanted.track.volume * fade, immediately = true)
        synchronized(lock) {
            // Something else may have been asked for in the meantime. Then this one is closed in the next turn.
            if (start === wanted) start = null
            isStarting = false
            parts = listOf(Part(wanted.track, used, 0, wanted.position))
        }
    }

    private fun open(track: Track, rate: Int?, isWanted: () -> Boolean): Decoder {
        val input = openInput(track)
        synchronized(lock) {
            if (!isWanted()) input.interrupt()
            opening += input
        }
        try {
            return Decoder(input, rate)
        } finally {
            synchronized(lock) { opening -= input }
        }
    }

    private fun jump(position: Double) {
        output?.stop()
        output?.flush()
        isRunning = false
        val (current, ahead) = synchronized(lock) { parts.first() to parts.drop(1) }
        // The next song may have been written already. It is needed again from its start.
        ahead.forEach { it.decoder.close() }
        if (ahead.isNotEmpty()) synchronized(lock) { next = ahead.first().track }
        current.decoder.seek(position)
        filter?.reset()
        synchronized(lock) {
            if (seek == position) seek = null
            written = 0
            hasEnded = false
            joinFailure = null
            parts = listOf(Part(current.track, current.decoder, 0, position))
        }
    }

    private fun pump() {
        val output = output ?: return
        val filter = filter ?: return
        if (synchronized(lock) { parts.isEmpty() }) return
        prepareNext()
        if (hasEnded || output.room < CHUNK) return
        synchronized(lock) {
            if (isLevelNew) {
                isLevelNew = false
                filter.set(equalizer)
                filter.setVolume((parts.last().track.volume) * fade, immediately = false)
            }
        }
        var filled = 0
        while (filled < CHUNK) {
            val part = synchronized(lock) { parts.last() }
            val count = part.decoder.read(chunk, filled * 2, CHUNK - filled)
            if (count > 0) {
                filter.process(chunk, filled * 2, count)
                filled += count
            }
            if (filled == CHUNK) break
            val following = try {
                takeNext(output.rate)
            } catch (error: NextFailedException) {
                synchronized(lock) { if (start == null && seek == null) joinFailure = error }
                null
            }
            if (following == null) {
                synchronized(lock) { hasEnded = next == null || joinFailure != null }
                break
            }
            filter.setVolume(following.first.volume * fade, immediately = true)
            synchronized(lock) { parts = parts + Part(following.first, following.second, written + filled, 0.0) }
        }
        if (filled > 0) {
            output.write(chunk, filled)
            synchronized(lock) { written += filled }
        }
    }

    /** Opens the next song shortly before it is needed, and right away when it is on the device. */
    private fun prepareNext() {
        val (wanted, remaining) = synchronized(lock) {
            val part = parts.last()
            val length = part.decoder.duration ?: 0.0
            next to length - part.offset - (written - part.start).toDouble() / (output?.rate ?: 44_100)
        }
        val ready = prepared
        if (ready != null && (ready.first.itemId != wanted?.itemId || ready.first.file != wanted.file)) forgetPrepared()
        if (wanted != null && prepared == null && remaining < if (wanted.file != null) 60 else 15) prepare(wanted)
    }

    private fun prepare(track: Track) {
        val rate = output?.rate ?: return
        prepared = track to CompletableFuture.supplyAsync {
            open(track, rate) { next?.itemId == track.itemId }
        }
    }

    private fun forgetPrepared() {
        prepared?.second?.whenComplete { decoder, _ -> decoder?.close() }
        prepared = null
    }

    private fun takeNext(rate: Int): Pair<Track, Decoder>? {
        val wanted = synchronized(lock) { next } ?: return null
        if (prepared?.first?.itemId != wanted.itemId) {
            forgetPrepared()
            prepare(wanted)
        }
        val waiting = prepared!!.second
        prepared = null
        val decoder = try {
            waiting.join()
        } catch (error: CompletionException) {
            throw NextFailedException(wanted.itemId, error.cause ?: error)
        }
        if (decoder.rate != rate) throw NextFailedException(wanted.itemId, UnreadableException("Another rate"))
        synchronized(lock) { if (next?.itemId == wanted.itemId) next = null }
        return wanted to decoder
    }

    private class NextFailedException(val itemId: String, cause: Throwable) : IOException(cause)

    /** Tells the main thread what can be heard now. */
    private fun report() {
        val advanced = mutableListOf<Part>()
        var isOver = false
        var failure: NextFailedException? = null
        val number: Int
        synchronized(lock) {
            number = generation
            while (parts.size > 1 && heard() >= parts[1].start) {
                advanced += parts[1]
                parts[0].decoder.close()
                parts = parts.drop(1)
            }
            if (hasEnded && parts.isNotEmpty() && (output?.pending ?: 0) == 0) {
                isOver = true
                failure = joinFailure
                joinFailure = null
                wantsSound = false
                parts.forEach { it.decoder.close() }
                parts = emptyList()
            }
        }
        for (part in advanced) answer(number) { it.onAdvanced(part.track.itemId) }
        if (isOver) failure?.let { fail(it, null) } ?: answer(number) { it.onEnded() }
    }

    private fun answer(number: Int, call: (AudioEngine.Listener) -> Unit) = post {
        if (synchronized(lock) { generation == number }) listener?.let(call)
    }

    private fun fail(error: Exception, begin: Start?) {
        val (id, number) = synchronized(lock) {
            isStarting = false
            // The song was left on purpose while it was waiting.
            if (start !== begin || seek != null || isStopping || isReleased) return
            val id = (error as? NextFailedException)?.itemId ?: begin?.track?.itemId ?: parts.lastOrNull()?.track?.itemId
            start = null
            wantsSound = false
            id to generation
        }
        val cause = if (error is NextFailedException) error.cause else error
        val problem = when (cause) {
            is NoOutputException -> PlaybackProblem.NoOutput
            is RefusedException, is UnreadableException -> PlaybackProblem.Unreadable
            is IOException -> PlaybackProblem.Connection
            else -> PlaybackProblem.Unreadable
        }
        if (id != null) answer(number) { it.onProblem(id, problem) }
    }

    private companion object {
        const val CHUNK = 1024
    }
}
