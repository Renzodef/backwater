package app.backwater

import app.backwater.audio.AudioEngine
import app.backwater.audio.Decoder
import app.backwater.audio.DesktopAudioEngine
import app.backwater.audio.Equalizer
import app.backwater.audio.EqualizerFilter
import app.backwater.audio.FileInput
import app.backwater.audio.LineOutput
import app.backwater.audio.MediaInput
import app.backwater.audio.PcmOutput
import app.backwater.audio.PlaybackProblem
import app.backwater.audio.Track
import app.backwater.core.Song
import java.io.File
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.log10
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** Keeps every sample instead of playing it. Nothing is heard during the tests. */
class MemoryOutput(override val rate: Int) : PcmOutput {
    private val parts = mutableListOf<FloatArray>()
    var flushes = 0
        private set
    @Volatile private var isStarted = false

    override val room: Int get() = if (isStarted) 1 shl 20 else 0
    override val pending = 0

    override fun write(samples: FloatArray, frames: Int) = synchronized(parts) { parts += samples.copyOf(frames * 2) }.let { }
    override fun start() { isStarted = true }
    override fun stop() { isStarted = false }
    override fun flush() = synchronized(parts) { flushes++; parts.clear() }
    override fun close() = Unit

    fun samples(): FloatArray = synchronized(parts) {
        val all = FloatArray(parts.sumOf { it.size })
        var place = 0
        for (part in parts) { part.copyInto(all, place); place += part.size }
        all
    }
}

/**
 * A recording without any silence is cut in two and put together again by the engine.
 * The two halves come from FFmpeg, see `multiplatform/tools/make-test-audio.sh`.
 */
class DesktopAudioTest {
    private val folder = File("src/desktopTest/resources/audio")

    private fun decode(name: String, rate: Int? = null): FloatArray = Decoder(FileInput(File(folder, name)), rate).use { decoder ->
        val all = ArrayList<FloatArray>()
        while (true) {
            val piece = FloatArray(4096 * 2)
            val count = decoder.read(piece, 0, 4096)
            if (count < 0) break
            all += piece.copyOf(count * 2)
        }
        FloatArray(all.sumOf { it.size }).also { target ->
            var place = 0
            for (piece in all) {
                piece.copyInto(target, place)
                place += piece.size
            }
        }
    }

    private class Events : AudioEngine.Listener {
        val advanced = ConcurrentLinkedQueue<String>()
        val problems = ConcurrentLinkedQueue<Pair<String, PlaybackProblem>>()
        @Volatile var isOver = false

        override fun onAdvanced(itemId: String) { advanced += itemId }
        override fun onEnded() { isOver = true }
        override fun onProblem(itemId: String, problem: PlaybackProblem) { problems += itemId to problem }
        override fun onPlayingChanged(isPlaying: Boolean) = Unit
    }

    private fun waitFor(what: String, condition: () -> Boolean) {
        val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(20)
        while (!condition()) {
            assertTrue(System.nanoTime() < end, "Waited too long for $what")
            Thread.sleep(5)
        }
    }

    private fun track(name: String, volume: Float = 1f) = Track(name, Song(name), file = File(folder, name).path, volume = volume)

    private fun play(first: Track, second: Track?, equalizer: Equalizer = Equalizer(), check: (Events, MemoryOutput, DesktopAudioEngine) -> Unit) {
        val outputs = mutableListOf<MemoryOutput>()
        val events = Events()
        val engine = DesktopAudioEngine({ FileInput(File(it.file!!)) }, { rate -> MemoryOutput(rate).also { outputs += it } }, { it() })
        try {
            engine.listener = events
            engine.setEqualizer(equalizer)
            engine.play(first, second, 0.0, true)
            waitFor("the end") { events.isOver || events.problems.isNotEmpty() }
            assertEquals(1, outputs.size, "The output has to stay open")
            check(events, outputs.single(), engine)
        } finally {
            engine.release()
        }
    }

    /** How far the sound is from the original, in decibels, over a few milliseconds around a frame. */
    private fun error(sound: FloatArray, original: FloatArray, frame: Int, frames: Int): Double {
        val range = (frame - frames / 2) * 2 until (frame + frames / 2) * 2
        val noise = range.sumOf { ((sound[it] - original[it]).toDouble()).let { d -> d * d } }
        val signal = range.sumOf { original[it].toDouble() * original[it] }
        return 10 * log10((noise + 1e-12) / signal)
    }

    @Test fun losslessHalvesAreTheWhole() {
        val whole = decode("whole.flac")
        play(track("a.flac"), track("b.flac")) { events, output, _ ->
            assertEquals(listOf("b.flac"), events.advanced.toList())
            assertContentEquals(whole, output.samples())
        }
    }

    @Test fun mp3HalvesMeetExactly() = halvesMeet("mp3")

    @Test fun aacHalvesMeetExactly() = halvesMeet("m4a")

    @Test fun iTunesTagsAreRead() {
        assertEquals(CUT * 2, decode("tagged.m4a").size)
    }

    private fun halvesMeet(kind: String) {
        val whole = decode("whole.flac")
        play(track("a.$kind"), track("b.$kind")) { _, output, _ ->
            val sound = output.samples()
            assertEquals(whole.size, sound.size, "No sample too many and none too few")
            // Compared with the middle of a song the join may be a little less exact, because the encoder
            // never heard the other half. A pause of one frame, or a shift by one sample, is far above this.
            val usual = error(sound, whole, CUT / 2, 1024)
            val join = error(sound, whole, CUT, 512)
            assertTrue(usual < -15, "$kind differs by $usual dB in the middle of a song")
            assertTrue(join < -8, "$kind differs by $join dB at the join")
            val shifted = FloatArray(whole.size) { if (it < CUT * 2) whole[it] else whole[it - 2] }
            assertTrue(join < error(shifted, whole, CUT + 256, 512) - 3, "$kind is as far off as a shift by one sample")
        }
    }

    @Test fun anotherRateIsConvertedWithoutAGap() {
        play(track("a.flac"), track("b48.flac")) { _, output, _ ->
            val sound = output.samples()
            assertEquals(44_100, output.rate)
            assertTrue(abs(sound.size / 2 - CUT * 2) < 64, "${sound.size / 2} frames")
            val level = (CUT - 200 until CUT + 200).map { abs(sound[it * 2]) }.chunked(40).minOf { it.max() }
            assertTrue(level > 0.02, "Silence at the join: $level")
        }
    }

    @Test fun volumeChangesExactlyAtTheJoin() {
        val whole = decode("whole.flac")
        play(track("a.flac", volume = 0.5f), track("b.flac", volume = 0.25f)) { _, output, _ ->
            val expected = FloatArray(whole.size) { whole[it] * if (it < CUT * 2) 0.5f else 0.25f }
            assertContentEquals(expected, output.samples())
        }
    }

    @Test fun equalizerGoesThroughTheJoin() {
        val equalizer = Equalizer(Equalizer.Preset.MoreBass)
        val expected = decode("whole.flac")
        EqualizerFilter(44_100, 2).apply { set(equalizer, immediately = true) }.process(expected)
        play(track("a.flac"), track("b.flac"), equalizer) { _, output, _ ->
            val sound = output.samples()
            assertEquals(expected.size, sound.size)
            assertTrue(expected.indices.all { abs(expected[it] - sound[it]) < 1e-5 })
        }
    }

    @Test fun seekingIsExact() {
        val whole = decode("whole.flac")
        for (kind in listOf("flac", "mp3", "m4a")) Decoder(FileInput(File(folder, "a.$kind"))).use { decoder ->
            val frame = 30_011
            decoder.seek(frame / 44_100.0)
            val piece = FloatArray(8192 * 2)
            assertEquals(8192, decoder.read(piece, 0, 8192))
            val part = whole.copyOfRange(frame * 2, (frame + 8192) * 2)
            // The first milliseconds after a jump are not exact in a compressed file.
            assertTrue(error(piece, part, 5000, 4096) < -15, "$kind is elsewhere after a jump")
            decoder.seek(0.0)
            decoder.read(piece, 0, 8192)
            assertTrue(error(piece, whole, 5000, 4096) < -15, "$kind is elsewhere back at the start")
        }
    }

    @Test fun knowsHowLongASongIs() {
        for (name in listOf("a.flac", "a.mp3", "a.m4a")) Decoder(FileInput(File(folder, name))).use {
            assertEquals(CUT / 44_100.0, assertNotNull(it.duration), 0.06, name)
        }
    }

    @Test fun aFileThatIsNoSongIsReported() {
        val events = Events()
        val engine = DesktopAudioEngine({ FileInput(File("build.gradle.kts")) }, ::MemoryOutput, { it() })
        engine.listener = events
        engine.play(Track("x", Song("x")), null, 0.0, true)
        waitFor("a problem") { events.problems.isNotEmpty() }
        assertEquals("x" to PlaybackProblem.Unreadable, events.problems.single())
        engine.release()
    }

    @Test fun aNextSongThatCannotBeReadIsReportedAtTheJoin() {
        play(track("a.flac"), Track("bad", Song("bad"), file = "build.gradle.kts")) { events, output, _ ->
            assertEquals(listOf("bad" to PlaybackProblem.Unreadable), events.problems.toList())
            assertEquals(CUT * 2, output.samples().size)
        }
    }

    @Test fun samplesKeepTheirValueOnTheWayOut() {
        val values = floatArrayOf(0f, 1f, -1f, 0.5f, -0.25f, 1234 / 32_768f, -32_767 / 32_768f, 2f)
        val target = ByteArray(values.size * 2)
        LineOutput.toBytes(values, values.size, 2, target)
        val numbers = List(values.size) { (target[it * 2 + 1].toInt() shl 8) or (target[it * 2].toInt() and 0xff) }
        assertEquals(listOf(0, 32_767, -32_768, 16_384, -8192, 1234, -32_767, 32_767), numbers)
    }

    private companion object {
        /** The recording lasts four seconds and is cut in the middle, at a place that suits no codec. */
        const val CUT = 88_211
    }

    /** The server does not know how long a song will be while it converts it. */
    @Test
    fun aSongOfUnknownLengthEndsExactly() {
        for (name in listOf("a.mp3", "a.flac", "a.m4a")) {
            val file = FileInput(File(folder, name))
            val input = object : MediaInput by file {
                override val size = -1L
            }
            val frames = Decoder(input).use { decoder ->
                val piece = FloatArray(4096 * 2)
                generateSequence { decoder.read(piece, 0, 4096).takeIf { it >= 0 } }.sum()
            }
            assertEquals(CUT, frames, name)
        }
    }
}
