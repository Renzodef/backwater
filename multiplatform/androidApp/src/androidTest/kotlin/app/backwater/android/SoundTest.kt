package app.backwater.android

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.backwater.audio.AndroidAudioEngine
import app.backwater.audio.AudioEngine
import app.backwater.audio.Equalizer
import app.backwater.audio.PlaybackProblem
import app.backwater.audio.Track
import app.backwater.core.Song
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.math.abs
import kotlin.math.sqrt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Plays with the decoders of the phone and looks at the samples on their way to the output. */
@RunWith(AndroidJUnit4::class)
class SoundTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    private fun file(name: String) = File(context.cacheDir, "test-$name").also { file ->
        instrumentation.context.assets.open("audio/$name").use { source -> file.outputStream().use(source::copyTo) }
    }

    private fun track(name: String, volume: Float = 1f) = Track(name, Song(name, name), file = file(name).path, volume = volume)

    private fun play(vararg tracks: Track, equalizer: Equalizer = Equalizer()): Pair<ShortArray, List<String>> {
        val parts = CopyOnWriteArrayList<ShortArray>()
        val events = CopyOnWriteArrayList<String>()
        var engine: AndroidAudioEngine? = null
        instrumentation.runOnMainSync {
            engine = AndroidAudioEngine(context, "Test").also {
                it.sound.tap = { samples, _ -> parts += samples }
                it.setEqualizer(equalizer)
                it.listener = object : AudioEngine.Listener {
                    override fun onAdvanced(itemId: String) { events += "advanced $itemId" }
                    override fun onEnded() { events += "ended" }
                    override fun onProblem(itemId: String, problem: PlaybackProblem) { events += "$problem $itemId" }
                    override fun onPlayingChanged(isPlaying: Boolean) = Unit
                }
                it.play(tracks[0], tracks.getOrNull(1), 0.0, true)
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

    @Test
    fun aFileThatIsNoSongIsReported() {
        val file = File(context.cacheDir, "test-text.mp3").apply { writeText("This is not music. ".repeat(500)) }
        val (_, events) = play(Track("text", Song("text", "Text"), file = file.path))
        assertEquals(listOf("Unreadable text"), events)
    }

    private companion object {
        const val CUT = 88211
    }
}
