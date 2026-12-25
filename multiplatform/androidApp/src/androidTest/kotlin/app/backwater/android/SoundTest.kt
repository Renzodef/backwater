@file:androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)

package app.backwater.android

import android.content.Intent
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.backwater.audio.AndroidAudioEngine
import app.backwater.audio.AudioEngine
import app.backwater.audio.Equalizer
import app.backwater.audio.PlaybackProblem
import app.backwater.audio.Track
import app.backwater.core.Song
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Plays with the decoders of the phone and looks at the samples on their way to the output. */
@RunWith(AndroidJUnit4::class)
class SoundTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    /** Since Android 15 only an app that is on the screen, or has a service in front, may start to play. */
    @Before
    fun openTheApp() {
        instrumentation.startActivitySync(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun file(name: String) = File(context.cacheDir, "test-" + name.replace('/', '-')).also { file ->
        instrumentation.context.assets.open("audio/$name").use { source -> file.outputStream().use(source::copyTo) }
    }

    private fun track(name: String, volume: Float = 1f) = Track(name, Song(name, name), file = file(name).path, volume = volume)

    private var openings = 0
    private var rates = emptySet<Int>()

    /** With [decodesFlac] the app does the work of the decoder that phones before Android 8.1 do not have. */
    private fun play(vararg tracks: Track, equalizer: Equalizer = Equalizer(), from: Double = 0.0, decodesFlac: Boolean? = null): Pair<ShortArray, List<String>> {
        val parts = CopyOnWriteArrayList<ShortArray>()
        val events = CopyOnWriteArrayList<String>()
        openings = 0
        rates = emptySet()
        var engine: AndroidAudioEngine? = null
        instrumentation.runOnMainSync {
            engine = (if (decodesFlac == null) AndroidAudioEngine(context, "Test") else AndroidAudioEngine(context, "Test", decodesFlac)).also {
                it.sound.tap = { samples, rate ->
                    parts += samples
                    rates = rates + rate
                }
                it.player.addAnalyticsListener(object : AnalyticsListener {
                    override fun onAudioTrackInitialized(eventTime: AnalyticsListener.EventTime, audioTrackConfig: AudioSink.AudioTrackConfig) {
                        openings++
                    }
                })
                it.setEqualizer(equalizer)
                it.listener = object : AudioEngine.Listener {
                    override fun onAdvanced(itemId: String) { events += "advanced $itemId" }
                    override fun onEnded() { events += "ended" }
                    override fun onProblem(itemId: String, problem: PlaybackProblem) { events += "$problem $itemId" }
                    override fun onPlayingChanged(isPlaying: Boolean) = Unit
                }
                it.play(tracks[0], tracks.getOrNull(1), from, true)
            }
        }
        val end = System.currentTimeMillis() + 60_000
        while (events.none { it == "ended" || it.startsWith("Unreadable") } && System.currentTimeMillis() < end) Thread.sleep(50)
        instrumentation.runOnMainSync { engine?.release() }
        val all = ShortArray(parts.sumOf { it.size })
        var place = 0
        for (part in parts) {
            part.copyInto(all, place)
            place += part.size
        }
        return all to events
    }

    /** How far two recordings are apart, in a part of them. */
    private fun distance(left: ShortArray, right: ShortArray, frame: Int, frames: Int): Double {
        var sum = 0.0
        for (index in frame * 2 until (frame + frames) * 2) sum += (left[index] - right[index]).let { it.toDouble() * it }
        return sqrt(sum / (frames * 2))
    }

    @Test
    fun losslessHalvesAreTheWhole() {
        val (whole) = play(track("whole.flac"))
        val (halves, events) = play(track("a.flac"), track("b.flac"))
        assertEquals(listOf("advanced b.flac", "ended"), events)
        assertEquals(2 * CUT * 2, whole.size)
        assertTrue("The two halves are not the whole", whole.contentEquals(halves))
    }

    @Test
    fun flacPlaysWithoutADecoderOfThePhone() {
        val (whole, events) = play(track("whole.flac"), decodesFlac = true)
        assertEquals(listOf("ended"), events)
        assertEquals(2 * CUT * 2, whole.size)
        assertTrue("The decoder of the phone hears something else", whole.contentEquals(play(track("whole.flac")).first))
        assertTrue("The two halves are not the whole", whole.contentEquals(play(track("a.flac"), track("b.flac"), decodesFlac = true).first))

        // From a place in the middle, and with another kind of file behind it.
        val (rest) = play(track("whole.flac"), from = 3.0, decodesFlac = true)
        // ExoPlayer begins with the next whole block.
        assertTrue("${rest.size / 2} frames are left", 2 * CUT - 3 * 44_100 - rest.size / 2 in 0 until 4096)
        assertTrue("The end is another one", rest.contentEquals(whole.copyOfRange(whole.size - rest.size, whole.size)))
        val (mixed, order) = play(track("a.flac"), track("b.mp3"), decodesFlac = true)
        assertEquals(listOf("advanced b.mp3", "ended"), order)
        assertEquals(1, openings)
        assertTrue(whole.copyOf(2 * CUT).contentEquals(mixed.copyOf(2 * CUT)))
    }

    /** More bits and more samples than usual, and fewer. */
    @Test
    fun unusualFlacPlaysWithoutADecoderOfThePhone() {
        for ((name, frames) in listOf("flac/hires.flac" to 38_400, "flac/eight.flac" to 4_000)) {
            val (sound, events) = play(track(name), decodesFlac = true)
            assertEquals(listOf("ended"), events)
            assertEquals(name, frames, sound.size / if (name == "flac/eight.flac") 1 else 2)
        }
    }

    @Test
    fun mp3HalvesMeet() = halvesMeet("a.mp3", "b.mp3")

    @Test
    fun aacHalvesMeet() = halvesMeet("tagged.m4a", "b.m4a")

    /** Without the tag of iTunes the phone does not know where in the last block the song ends. */
    @Test
    fun untaggedAacAddsLessThanABlock() {
        val (halves, events) = play(track("a.m4a"), track("b.m4a"))
        assertEquals(listOf("advanced b.m4a", "ended"), events)
        assertTrue("There are ${halves.size / 2 - 2 * CUT} frames too many", halves.size / 2 - 2 * CUT in 0..2 * 1023)
    }

    private fun halvesMeet(first: String, second: String) {
        val (whole) = play(track("whole.flac"))
        val (halves, events) = play(track(first), track(second))
        assertEquals(listOf("advanced $second", "ended"), events)
        // The end of the last song may be a little longer, what matters is that nothing is added in the middle.
        assertTrue("$first has ${halves.size / 2} frames instead of ${2 * CUT}", abs(halves.size / 2 - 2 * CUT) <= 1200)
        val elsewhere = distance(halves, whole, CUT + 20_000, 8192)
        val before = distance(halves, whole, CUT - 2048, 2048)
        val after = distance(halves, whole, CUT, 2048)
        assertTrue("$first differs by $before before and $after after the join, and by $elsewhere elsewhere", before < elsewhere * 4 + 40 && after < elsewhere * 4 + 40)
    }

    @Test
    fun volumeChangesExactlyAtTheJoin() {
        val (whole) = play(track("whole.flac"))
        val (halves) = play(track("a.flac"), track("b.flac", volume = 0.5f))
        for (frame in intArrayOf(CUT - 400, CUT - 1)) assertEquals(whole[frame * 2].toInt(), halves[frame * 2].toInt())
        for (frame in intArrayOf(CUT, CUT + 1, CUT + 5000)) assertTrue(abs(whole[frame * 2] / 2.0 - halves[frame * 2]) <= 1)
    }

    @Test
    fun equalizerGoesThroughTheJoin() {
        val equalizer = Equalizer(preset = Equalizer.Preset.MoreBass)
        val (whole) = play(track("whole.flac"), equalizer = equalizer)
        val (halves) = play(track("a.flac"), track("b.flac"), equalizer = equalizer)
        assertEquals(whole.size, halves.size)
        assertTrue(distance(whole, halves, 0, 2 * CUT) < 1)
    }

    /** A recording of a tone that starts at its beginning. */
    private fun tone(rate: Int, channels: Int = 2, seconds: Int = 2): Track {
        val name = "tone-$rate-$channels.wav"
        val size = rate * seconds * channels * 2
        val bytes = ByteBuffer.allocate(44 + size).order(ByteOrder.LITTLE_ENDIAN)
        bytes.put("RIFF".toByteArray()).putInt(36 + size).put("WAVEfmt ".toByteArray()).putInt(16).putShort(1).putShort(channels.toShort())
        bytes.putInt(rate).putInt(rate * channels * 2).putShort((channels * 2).toShort()).putShort(16).put("data".toByteArray()).putInt(size)
        for (frame in 0 until rate * seconds) repeat(channels) { bytes.putShort((TONE_LEVEL * sin(2 * PI * TONE * frame / rate)).roundToInt().toShort()) }
        File(context.cacheDir, "test-$name").writeBytes(bytes.array())
        return Track(name, Song(name, name), file = File(context.cacheDir, "test-$name").path)
    }

    /** The largest difference from one tone that never stops, in a part around the join. */
    private fun worst(sound: ShortArray, rate: Int, frames: IntRange) =
        frames.maxOf { abs(sound[it * 2] - TONE_LEVEL * sin(2 * PI * TONE * it / rate)) }

    @Test
    fun songsWithDifferentRatesMeet() {
        for ((first, second) in listOf(44_100 to 48_000, 48_000 to 44_100, 44_100 to 96_000)) {
            val (sound, events) = play(tone(first), tone(second))
            assertEquals(listOf("advanced tone-$second-2.wav", "ended"), events)
            assertEquals("The output was opened again between $first and $second", 1, openings)
            assertEquals(setOf(first), rates)
            assertEquals("$first and $second", 4 * first, sound.size / 2)
            // One sample missing or too much would already be a difference of more than a thousand here.
            val difference = worst(sound, first, 0 until 4 * first)
            // Where a recording begins or ends there is nothing on the other side to make new samples of.
            val inside = worst(sound, first, 2 * first + 200 until 4 * first - 200)
            assertTrue("$first and $second differ by $difference at most and by $inside inside", difference < 700 && inside < 3)
        }
    }

    @Test
    fun aSongWithOneChannelFollowsOneWithTwo() {
        val (sound, events) = play(tone(44_100), tone(48_000, channels = 1))
        assertEquals(listOf("advanced tone-48000-1.wav", "ended"), events)
        assertEquals(1, openings)
        assertEquals(4 * 44_100, sound.size / 2)
        assertTrue(worst(sound, 44_100, 2 * 44_100 + 200 until 4 * 44_100 - 200) < 3)
    }

    @Test
    fun musicAfterAnOldRecordingKeepsItsRate() {
        val (sound) = play(tone(22_050), tone(44_100))
        assertEquals(2, openings)
        assertEquals(setOf(22_050, 44_100), rates)
        assertEquals(2 * 22_050 + 2 * 44_100, sound.size / 2)
    }

    @Test
    fun aFileThatIsNoSongIsReported() {
        val file = File(context.cacheDir, "test-text.mp3").apply { writeText("This is not music. ".repeat(500)) }
        val (_, events) = play(Track("text", Song("text", "Text"), file = file.path))
        assertEquals(listOf("Unreadable text"), events)
    }

    private companion object {
        const val CUT = 88211
        const val TONE = 1000.0
        const val TONE_LEVEL = 10_000.0
    }
}
