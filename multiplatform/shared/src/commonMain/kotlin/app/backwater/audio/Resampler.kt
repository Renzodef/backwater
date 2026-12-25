package app.backwater.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Brings sound to another sample rate. Each new sample is made of the old ones around it, weighted with a sinc
 * under a Kaiser window. What the lower of the two rates cannot hold is removed, so nothing folds back into the music.
 *
 * It adds no delay: the first sample that comes out belongs to the first one that went in, and [drain] gives the
 * rest, so the length stays the same to the sample.
 */
class Resampler(val from: Int, val to: Int, private val channels: Int) {
    private val up: Int
    private val down: Int
    /** How many old samples on each side a new one is made of. */
    private val reach: Int
    /** The weights for every place between two old samples, one row after the other. */
    private val weights: FloatArray

    init {
        require(canConvert(from, to))
        val divisor = gcd(from, to)
        up = to / divisor
        down = from / divisor
        val cutoff = min(1.0, to.toDouble() / from)
        reach = ceil(ZERO_CROSSINGS / cutoff).toInt()
        weights = FloatArray(up * 2 * reach)
        val row = DoubleArray(2 * reach)
        for (phase in 0 until up) {
            for (index in row.indices) row[index] = weight(index - (reach - 1) - phase.toDouble() / up, cutoff)
            // Every row has the same sum, or a steady level would come out as a hum.
            val sum = row.sum()
            for (index in row.indices) weights[phase * row.size + index] = (row[index] / sum).toFloat()
        }
    }

    private fun weight(distance: Double, cutoff: Double): Double {
        val place = distance / reach
        if (abs(place) >= 1) return 0.0
        val angle = PI * distance * cutoff
        val sinc = if (abs(angle) < 1e-9) 1.0 else sin(angle) / angle
        return sinc * bessel(SHARPNESS * sqrt(1 - place * place))
    }

    /** Old samples that are still needed, with silence before the first one. */
    private var kept = FloatArray((2 * reach + 4096) * channels)
    private var frames = reach - 1
    /** The place of the next new sample among the kept ones is `next + phase / up`. */
    private var next = reach - 1
    private var phase = 0
    private var taken = 0L
    private var given = 0L

    /** Room that is enough for what comes out of this many frames. */
    fun room(frames: Int): Int = ((frames + 2L * reach) * up / down + 2).toInt() * channels

    /** Takes [count] frames and writes what they give to [output]. Returns the number of new frames. */
    fun process(input: FloatArray, count: Int, output: FloatArray): Int {
        taken += count
        append(input, count)
        return give(output, Long.MAX_VALUE)
    }

    /** What is left after the last sample. After this it starts anew. */
    fun drain(output: FloatArray): Int {
        append(null, reach)
        val count = give(output, (taken * up + down / 2) / down)
        kept.fill(0f)
        frames = reach - 1
        next = reach - 1
        phase = 0
        taken = 0
        given = 0
        return count
    }

    private fun append(input: FloatArray?, count: Int) {
        val used = next - (reach - 1)
        if (used > 0) {
            kept.copyInto(kept, 0, used * channels, frames * channels)
            frames -= used
            next -= used
        }
        val size = (frames + count) * channels
        if (size > kept.size) kept = kept.copyOf(maxOf(size, kept.size * 2))
        if (input != null) input.copyInto(kept, frames * channels, 0, count * channels) else kept.fill(0f, frames * channels, size)
        frames += count
    }

    private fun give(output: FloatArray, limit: Long): Int {
        val width = 2 * reach
        var count = 0
        while (next + reach < frames && given < limit) {
            val row = phase * width
            val start = (next - (reach - 1)) * channels
            for (channel in 0 until channels) {
                var sum = 0f
                var place = start + channel
                for (index in row until row + width) {
                    sum += weights[index] * kept[place]
                    place += channels
                }
                output[count * channels + channel] = sum
            }
            count++
            given++
            phase += down
            next += phase / up
            phase %= up
        }
        return count
    }

    companion object {
        /** With these two, everything up to 20 kHz stays as it is and what folds back is 110 dB lower. */
        private const val ZERO_CROSSINGS = 48.0
        private const val SHARPNESS = 11.0
        private const val MOST_ROWS = 1000

        /** Rates that have nearly nothing in common would need a huge table. No music comes in them. */
        fun canConvert(from: Int, to: Int): Boolean = from > 0 && to > 0 && to / gcd(from, to) <= MOST_ROWS

        private tailrec fun gcd(a: Int, b: Int): Int = if (b == 0) a else gcd(b, a % b)

        /** The modified Bessel function of the first kind, which the window is made of. */
        private fun bessel(x: Double): Double {
            var sum = 1.0
            var term = 1.0
            var step = 1
            while (term > sum * 1e-17) {
                term *= (x / (2 * step)) * (x / (2 * step))
                sum += term
                step++
            }
            return sum
        }
    }
}
