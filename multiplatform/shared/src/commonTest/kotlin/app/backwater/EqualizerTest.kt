package app.backwater

import app.backwater.audio.Equalizer
import app.backwater.audio.EqualizerFilter
import app.backwater.audio.EqualizerResponse
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class EqualizerTest {
    private val rate = 44_100

    private fun tone(frequency: Double, frames: Int, amplitude: Double = 0.25) =
        FloatArray(frames * 2) { (amplitude * sin(2 * PI * frequency * (it / 2) / rate)).toFloat() }

    private fun level(samples: FloatArray, skip: Int): Double = sqrt(samples.drop(skip).sumOf { it.toDouble() * it } / (samples.size - skip))

    /** What a tone gains or loses on its way through the filter. */
    private fun measured(equalizer: Equalizer, frequency: Double): Double {
        val samples = tone(frequency, rate)
        val before = level(samples, rate)
        EqualizerFilter(rate, 2).apply { set(equalizer, immediately = true) }.process(samples)
        return 20 * log10(level(samples, rate) / before)
    }

    @Test fun oneBandMovesItsFrequencyByWhatItSays() {
        for (band in 0 until Equalizer.BANDS) for (gain in listOf(-12.0, -3.0, 6.0, 12.0)) {
            val response = EqualizerResponse(Equalizer().withGain(band, gain).gains, 48_000.0)
            assertEquals(gain, response.at(Equalizer.frequencies[band]), 0.01)
        }
    }

    @Test fun soundFollowsTheResponse() {
        for (preset in Equalizer.Preset.entries) {
            val equalizer = Equalizer(preset, listOf(3.0, -4.0, 5.0, 0.0, -6.0, 2.0, 0.0, 7.0, -2.0, 1.0))
            val response = EqualizerResponse(equalizer.gains, rate.toDouble())
            for (frequency in listOf(63.0, 440.0, 1000.0, 5000.0, 12_000.0)) {
                assertEquals(response.at(frequency) + response.headroom, measured(equalizer, frequency), 0.1, "$preset at $frequency Hz")
            }
        }
    }

    @Test fun nothingGetsLouderThanTheFile() {
        for (preset in Equalizer.Preset.entries) {
            val response = EqualizerResponse(Equalizer(preset, List(10) { 12.0 }).gains, rate.toDouble())
            var frequency = 20.0
            while (frequency < 20_000) {
                assertTrue(response.at(frequency) + response.headroom < 0.01, "$preset at $frequency Hz")
                frequency *= 1.01
            }
        }
    }

    @Test fun flatLeavesEverySampleAlone() {
        val random = Random(1)
        val samples = FloatArray(8192) { random.nextFloat() * 2 - 1 }
        val copy = samples.copyOf()
        val filter = EqualizerFilter(rate, 2)
        filter.set(Equalizer(Equalizer.Preset.Off))
        filter.process(samples)
        assertTrue(filter.changesNothing)
        assertTrue(samples.contentEquals(copy))
    }

    @Test fun turningItOffEndsUntouched() {
        val filter = EqualizerFilter(rate, 2)
        filter.set(Equalizer(Equalizer.Preset.MoreBass))
        filter.process(tone(100.0, rate))
        assertFalse(filter.changesNothing)
        filter.set(Equalizer())
        filter.process(tone(100.0, rate))
        assertTrue(filter.changesNothing)
    }

    /** A click is a jump between two samples that the tone itself cannot make. */
    @Test fun changingBandsMakesNoClick() {
        val frequency = 200.0
        val samples = tone(frequency, rate, amplitude = 0.5)
        val filter = EqualizerFilter(rate, 2)
        val choices = listOf(Equalizer.Preset.MoreBass, Equalizer.Preset.LessBass, Equalizer.Preset.Voice, Equalizer.Preset.Off, Equalizer.Preset.Quiet)
        val part = rate / 10
        for (index in 0 until 10) {
            filter.set(Equalizer(choices[index % choices.size]))
            filter.setVolume(if (index % 2 == 0) 0.4f else 1f, immediately = false)
            filter.process(samples, index * part * 2, part)
        }
        val largest = (2 until samples.size).maxOf { abs(samples[it] - samples[it - 2]) }
        assertTrue(largest < 0.5 * 2 * PI * frequency / rate * 1.6, "largest step $largest")
    }

    @Test fun pieceByPieceIsTheSameAsAtOnce() {
        val random = Random(4)
        val whole = FloatArray(20_000) { random.nextFloat() - 0.5f }
        val pieces = whole.copyOf()
        val equalizer = Equalizer(Equalizer.Preset.Voice)
        EqualizerFilter(rate, 2).apply { set(equalizer, immediately = true) }.process(whole)
        val filter = EqualizerFilter(rate, 2).apply { set(equalizer, immediately = true) }
        var frame = 0
        while (frame < 10_000) {
            val count = minOf(777, 10_000 - frame)
            filter.process(pieces, frame * 2, count)
            frame += count
        }
        assertTrue(whole.contentEquals(pieces))
    }

    @Test fun movingABandMakesThePresetYourOwn() {
        val own = Equalizer(Equalizer.Preset.Warm).withGain(5, 20.0)
        assertEquals(Equalizer.Preset.Custom, own.preset)
        assertEquals(12.0, own.gains[5])
        assertEquals(2.5, own.gains[0])
        assertEquals(own.gains, own.copy(preset = Equalizer.Preset.Bright).copy(preset = Equalizer.Preset.Custom).gains)
        assertTrue(Equalizer(Equalizer.Preset.Custom).isFlat)
    }
}
