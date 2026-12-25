package app.backwater.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlinx.serialization.Serializable

/** The ten bands and what the user made of them. The same numbers as in the Apple app. */
@Serializable
data class Equalizer(
    val preset: Preset = Preset.Off,
    /** Kept while a preset is chosen, so going back to the own setting brings it back. */
    val custom: List<Double> = List(BANDS) { 0.0 },
) {
    enum class Preset(internal val gains: List<Double>?) {
        Off(List(10) { 0.0 }),
        MoreBass(listOf(5.0, 4.5, 3.5, 2.0, 0.5, 0.0, 0.0, 0.0, 0.0, 0.0)),
        LessBass(listOf(-6.0, -5.0, -3.5, -2.0, -0.5, 0.0, 0.0, 0.0, 0.0, 0.0)),
        Voice(listOf(-4.0, -3.0, -1.5, 0.0, 2.0, 3.5, 3.5, 2.5, 0.5, -1.0)),
        Bright(listOf(0.0, 0.0, 0.0, 0.0, 0.0, 0.5, 1.5, 3.0, 4.0, 4.5)),
        Warm(listOf(2.5, 2.5, 2.0, 1.5, 0.5, 0.0, -0.5, -1.5, -2.5, -3.0)),
        Quiet(listOf(5.0, 4.0, 2.5, 0.5, -0.5, 0.0, 0.5, 1.5, 3.0, 4.0)),
        Custom(null),
    }

    /** Decibels for each band. */
    val gains: List<Double> get() = preset.gains ?: List(BANDS) { band -> custom.getOrNull(band)?.takeIf { it.isFinite() }?.coerceIn(-LIMIT, LIMIT) ?: 0.0 }

    val isFlat: Boolean get() = gains.all { abs(it) < 0.05 }

    /** An own setting without any change begins with the sound that was heard until then. */
    fun choosing(preset: Preset): Equalizer = if (preset == Preset.Custom && custom.all { abs(it) < 0.05 }) Equalizer(preset, gains) else copy(preset = preset)

    /** Moving one band of a preset makes it the user's own. */
    fun withGain(band: Int, gain: Double): Equalizer =
        if (band !in 0 until BANDS) this
        else Equalizer(Preset.Custom, gains.toMutableList().also { it[band] = gain.coerceIn(-LIMIT, LIMIT) })

    companion object {
        val frequencies = listOf(31.5, 63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0)
        const val BANDS = 10
        const val LIMIT = 12.0
    }
}

/** One peak filter after the well known recipe of Robert Bristow-Johnson, about one octave wide. */
internal class PeakFilter(frequency: Double, gain: Double, sampleRate: Double) {
    val b0: Double
    val b1: Double
    val b2: Double
    val a2: Double

    init {
        val amplitude = 10.0.pow(gain / 40)
        val angle = 2 * PI * frequency / sampleRate
        val alpha = sin(angle) / (2 * Q)
        val a0 = 1 + alpha / amplitude
        b0 = (1 + alpha * amplitude) / a0
        b1 = -2 * cos(angle) / a0
        b2 = (1 - alpha * amplitude) / a0
        a2 = (1 - alpha / amplitude) / a0
    }

    /** How much louder a frequency gets, as power. For this kind of filter a1 is the same as b1. */
    fun power(angle: Double): Double {
        val c1 = cos(angle)
        val s1 = sin(angle)
        val c2 = cos(2 * angle)
        val s2 = sin(2 * angle)
        val top = (b0 + b1 * c1 + b2 * c2).pow(2) + (b1 * s1 + b2 * s2).pow(2)
        val bottom = (1 + b1 * c1 + a2 * c2).pow(2) + (b1 * s1 + a2 * s2).pow(2)
        return top / bottom
    }

    companion object {
        const val Q = 1.414
    }
}

/** What the bands do to the sound, without playing any. */
class EqualizerResponse(gains: List<Double>, private val sampleRate: Double) {
    private val filters = gains.mapIndexedNotNull { band, gain ->
        val frequency = Equalizer.frequencies[band]
        if (abs(gain) < 0.05 || frequency >= sampleRate * 0.49) null else PeakFilter(frequency, gain, sampleRate)
    }

    /** Decibels at a frequency, before the headroom. */
    fun at(frequency: Double): Double = 10 * log10(filters.fold(1.0) { power, filter -> power * filter.power(2 * PI * frequency / sampleRate) })

    /** Lowers everything by as much as the bands raise the loudest frequency, so nothing is cut off. */
    val headroom: Double by lazy {
        if (filters.isEmpty()) return@lazy 0.0
        var highest = 0.0
        var step = ln(20.0)
        val end = ln(min(20_000.0, sampleRate * 0.499))
        while (step <= end) {
            highest = max(highest, at(exp(step)))
            step += 0.01
        }
        -highest
    }
}

/**
 * Applies the bands and the volume of a song to samples between -1 and 1.
 *
 * It keeps its memory from one song to the next, so the join is not heard, and it moves to new
 * settings over a twentieth of a second, so turning a band makes no noise. Not for several threads.
 */
class EqualizerFilter(private val sampleRate: Int, private val channels: Int) {
    private class Band(channels: Int) {
        var gain = 0.0
        var target = 0.0
        var filter: PeakFilter? = null
        val first = DoubleArray(channels)
        val second = DoubleArray(channels)
    }

    private val bands = List(Equalizer.BANDS) { Band(channels) }
    private var headroom = 0.0
    private var headroomTarget = 0.0
    private var volume = 1.0
    private var volumeTarget = 1.0
    private var stepsLeft = 0
    private var volumeStepsLeft = 0

    /** True when the samples come out as they went in. */
    val changesNothing: Boolean
        get() = stepsLeft == 0 && volumeStepsLeft == 0 && volume == 1.0 && headroom == 0.0 && bands.all { it.filter == null }

    fun set(equalizer: Equalizer, immediately: Boolean = false) {
        val gains = equalizer.gains
        if (gains.indices.all { bands[it].target == gains[it] }) return
        gains.forEachIndexed { index, gain -> bands[index].target = gain }
        headroomTarget = EqualizerResponse(gains, sampleRate.toDouble()).headroom
        stepsLeft = if (immediately) 1 else STEPS
        if (immediately) step()
    }

    /** Between two songs the volume changes at once, because the sound changes there anyway. */
    fun setVolume(value: Float, immediately: Boolean) {
        volumeTarget = value.toDouble()
        if (immediately) {
            volume = volumeTarget
            volumeStepsLeft = 0
        } else if (volumeTarget != volume) {
            volumeStepsLeft = STEPS
        }
    }

    fun reset() = bands.forEach { band ->
        band.first.fill(0.0)
        band.second.fill(0.0)
    }

    /** Works on [frames] times the number of channels, starting at [offset]. */
    fun process(samples: FloatArray, offset: Int = 0, frames: Int = (samples.size - offset) / channels) {
        var done = 0
        while (done < frames) {
            if (changesNothing) return
            val count = min(frames - done, BLOCK)
            val from = offset + done * channels
            if (stepsLeft > 0) step()
            for (band in bands) band.filter?.let { apply(it, band, samples, from, count) }
            applyVolume(samples, from, count)
            done += count
        }
    }

    private fun step() {
        for ((index, band) in bands.withIndex()) {
            if (band.gain == band.target) continue
            band.gain += (band.target - band.gain) / stepsLeft
            if (stepsLeft == 1) band.gain = band.target
            val frequency = Equalizer.frequencies[index]
            band.filter = if (abs(band.gain) < 0.001 || frequency >= sampleRate * 0.49) null else PeakFilter(frequency, band.gain, sampleRate.toDouble())
            if (band.filter == null) {
                band.first.fill(0.0)
                band.second.fill(0.0)
            }
        }
        headroom += (headroomTarget - headroom) / stepsLeft
        stepsLeft--
        if (stepsLeft == 0) headroom = headroomTarget
    }

    private fun apply(filter: PeakFilter, band: Band, samples: FloatArray, from: Int, count: Int) {
        val b0 = filter.b0
        val b1 = filter.b1
        val b2 = filter.b2
        val a2 = filter.a2
        for (channel in 0 until channels) {
            var first = band.first[channel]
            var second = band.second[channel]
            var index = from + channel
            repeat(count) {
                val input = samples[index].toDouble()
                val output = b0 * input + first
                first = b1 * input - b1 * output + second
                second = b2 * input - a2 * output
                samples[index] = output.toFloat()
                index += channels
            }
            band.first[channel] = if (abs(first) < TINY) 0.0 else first
            band.second[channel] = if (abs(second) < TINY) 0.0 else second
        }
    }

    private fun applyVolume(samples: FloatArray, from: Int, count: Int) {
        val before = volume
        if (volumeStepsLeft > 0) {
            volume += (volumeTarget - volume) / volumeStepsLeft
            volumeStepsLeft--
            if (volumeStepsLeft == 0) volume = volumeTarget
        }
        val level = 10.0.pow(headroom / 20)
        var current = before * level
        val slope = (volume - before) * level / count
        if (current == 1.0 && slope == 0.0) return
        var index = from
        repeat(count) {
            current += slope
            repeat(channels) { samples[index] = (samples[index] * current).toFloat(); index++ }
        }
    }

    private companion object {
        const val BLOCK = 64
        const val STEPS = 40
        const val TINY = 1e-20
    }
}
