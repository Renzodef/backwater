package app.backwater

import app.backwater.audio.Resampler
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ResamplerTest {
    private val pairs = listOf(44_100 to 48_000, 48_000 to 44_100, 96_000 to 44_100, 88_200 to 44_100, 192_000 to 48_000, 44_100 to 96_000, 32_000 to 44_100)

    private fun sine(rate: Int, frequency: Double, frames: Int, level: Double = 0.5) =
        FloatArray(frames) { (level * sin(2 * PI * frequency * it / rate)).toFloat() }

    /** In pieces of changing size, like the ones that a decoder hands out. */
    private fun convert(input: FloatArray, from: Int, to: Int, channels: Int = 1): FloatArray {
        val resampler = Resampler(from, to, channels)
        val result = mutableListOf<Float>()
        var place = 0
        var size = 1
        while (place < input.size / channels) {
            val count = minOf(size, input.size / channels - place)
            val output = FloatArray(resampler.room(count))
            val given = resampler.process(input.copyOfRange(place * channels, (place + count) * channels), count, output)
            repeat(given * channels) { result += output[it] }
            place += count
            size = size * 3 % 4999 + 1
        }
        val rest = FloatArray(resampler.room(0))
        val given = resampler.drain(rest)
        repeat(given * channels) { result += rest[it] }
        return result.toFloatArray()
    }

    /** The level of a frequency in the middle of the sound, and of everything that is not this frequency. */
    private fun measure(sound: FloatArray, rate: Int, frequency: Double): Triple<Double, Double, Double> {
        val edge = sound.size / 8
        val middle = edge until sound.size - edge
        var sines = 0.0
        var cosines = 0.0
        var ss = 0.0
        var cc = 0.0
        var sc = 0.0
        for (index in middle) {
            val s = sin(2 * PI * frequency * index / rate)
            val c = cos(2 * PI * frequency * index / rate)
            sines += sound[index] * s
            cosines += sound[index] * c
            ss += s * s
            cc += c * c
            sc += s * c
        }
        val determinant = ss * cc - sc * sc
        val a = (sines * cc - cosines * sc) / determinant
        val b = (cosines * ss - sines * sc) / determinant
        var rest = 0.0
        for (index in middle) {
            val angle = 2 * PI * frequency * index / rate
            val difference = sound[index] - a * sin(angle) - b * cos(angle)
            rest += difference * difference
        }
        return Triple(sqrt(a * a + b * b), b, sqrt(rest / (middle.last - middle.first + 1)))
    }

    private fun decibels(value: Double) = 20 * log10(value)

    @Test
    fun aToneKeepsItsLevelAndItsPlace() {
        for ((from, to) in pairs) for (frequency in listOf(50.0, 997.0, 10_007.0, 13_999.0, 20_000.0)) {
            // The lowest rate here holds nothing above 16 kHz.
            if (frequency > 14_000 && minOf(from, to) < 44_100) continue
            val (level, shift, noise) = measure(convert(sine(from, frequency, from), from, to), to, frequency)
            val name = "$from to $to at $frequency"
            assertTrue(abs(decibels(level / 0.5)) < 0.01, "$name: ${decibels(level / 0.5)} dB")
            assertTrue(abs(shift) < 0.0005, "$name is moved by $shift")
            // 16 bits hold a noise of -98 dB below the loudest tone, this stays below it.
            assertTrue(decibels(noise / 0.5) < -105, "$name: noise ${decibels(noise / 0.5)} dB")
        }
    }

    @Test
    fun whatTheLowerRateCannotHoldDoesNotFoldBack() {
        for ((from, to, frequency) in listOf(Triple(96_000, 44_100, 30_000.0), Triple(48_000, 44_100, 23_900.0), Triple(192_000, 48_000, 40_000.0))) {
            val sound = convert(sine(from, frequency, from), from, to)
            val edge = sound.size / 8
            val loudest = (edge until sound.size - edge).maxOf { abs(sound[it].toDouble()) }
            assertTrue(decibels(loudest / 0.5) < -100, "$frequency Hz from $from to $to leaves ${decibels(loudest / 0.5)} dB")
        }
    }

    @Test
    fun theLengthStaysTheSame() {
        for ((from, to) in pairs) for (frames in listOf(0, 1, 7, 1_000, 44_101, 100_003)) {
            val expected = ((frames.toLong() * to + from / 2) / from).toInt()
            assertEquals(expected, convert(FloatArray(frames) { 0.25f }, from, to).size, "$frames frames from $from to $to")
        }
    }

    @Test
    fun aSteadyLevelStaysSteady() {
        val sound = convert(FloatArray(20_000) { 0.25f }, 44_100, 48_000)
        for (index in 2_000 until sound.size - 2_000) assertEquals(0.25f, sound[index], 1e-6f)
    }

    @Test
    fun channelsStayApart() {
        val left = sine(48_000, 997.0, 48_000)
        val both = FloatArray(96_000) { if (it % 2 == 0) left[it / 2] else 0f }
        val sound = convert(both, 48_000, 44_100, channels = 2)
        assertEquals(88_200, sound.size)
        val alone = convert(left, 48_000, 44_100)
        for (index in alone.indices) {
            assertEquals(alone[index], sound[index * 2])
            assertEquals(0f, sound[index * 2 + 1])
        }
    }

    @Test
    fun itStartsAnewAfterTheEnd() {
        val resampler = Resampler(44_100, 48_000, 1)
        val input = sine(44_100, 440.0, 10_000)
        fun once(): List<Float> {
            val output = FloatArray(resampler.room(input.size))
            val first = resampler.process(input, input.size, output)
            val rest = FloatArray(resampler.room(0))
            val last = resampler.drain(rest)
            return output.take(first) + rest.take(last)
        }
        assertEquals(once(), once())
    }

    @Test
    fun strangeRatesAreLeftAlone() {
        assertTrue(Resampler.canConvert(44_100, 48_000))
        assertTrue(Resampler.canConvert(11_025, 44_100))
        assertFalse(Resampler.canConvert(44_100, 44_056))
        assertFalse(Resampler.canConvert(0, 44_100))
    }
}
