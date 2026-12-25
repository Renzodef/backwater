package app.backwater.audio

import java.io.Closeable
import javax.sound.sampled.AudioFormat
import javax.sound.sampled.AudioSystem
import javax.sound.sampled.DataLine
import javax.sound.sampled.LineUnavailableException
import javax.sound.sampled.SourceDataLine
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Where the samples go. It stays open from one song to the next, which is what makes the join exact. */
interface PcmOutput : Closeable {
    val rate: Int

    /** How many frames can be written now without waiting. */
    val room: Int

    /** Frames that were written and not heard yet. */
    val pending: Int

    fun write(samples: FloatArray, frames: Int)
    fun start()
    fun stop()

    /** Forgets what was not heard yet. */
    fun flush()
}

class NoOutputException(cause: Exception?) : Exception("No sound output", cause)

/** The sound output of the computer, through Java Sound. */
class LineOutput private constructor(private val line: SourceDataLine, override val rate: Int, private val bytes: Int) : PcmOutput {
    private val frameSize = bytes * 2
    private var buffer = ByteArray(0)

    override val room: Int get() = line.available() / frameSize
    override val pending: Int get() = max(0, (line.bufferSize - line.available()) / frameSize)

    override fun write(samples: FloatArray, frames: Int) {
        val size = frames * frameSize
        if (buffer.size < size) buffer = ByteArray(size)
        toBytes(samples, frames * 2, bytes, buffer)
        line.write(buffer, 0, size)
    }

    override fun start() = line.start()
    override fun stop() = line.stop()
    override fun flush() = line.flush()
    override fun close() = line.close()

    companion object {
        /** A third of a second. Short enough for the equalizer to answer, long enough for a busy computer. */
        private const val SECONDS = 0.3

        fun open(rate: Int): LineOutput {
            var failure: Exception? = null
            for (candidate in listOf(rate, 48_000, 44_100).distinct()) for (bytes in listOf(3, 2)) {
                val format = AudioFormat(candidate.toFloat(), bytes * 8, 2, true, false)
                try {
                    val line = AudioSystem.getLine(DataLine.Info(SourceDataLine::class.java, format)) as SourceDataLine
                    line.open(format, (candidate * SECONDS).toInt() * bytes * 2)
                    return LineOutput(line, candidate, bytes)
                } catch (error: LineUnavailableException) {
                    failure = error
                } catch (error: IllegalArgumentException) {
                    failure = error
                } catch (error: SecurityException) {
                    failure = error
                }
            }
            throw NoOutputException(failure)
        }

        /** Whole numbers with the lowest byte first. A sample that came from such a number gets the same one back. */
        internal fun toBytes(samples: FloatArray, count: Int, bytes: Int, target: ByteArray) {
            val scale = if (bytes == 3) 8_388_608f else 32_768f
            val highest = scale.toInt() - 1
            var place = 0
            for (index in 0 until count) {
                val value = (samples[index] * scale).let { if (it.isNaN()) 0 else min(highest, max(-highest - 1, it.roundToInt())) }
                target[place++] = value.toByte()
                target[place++] = (value shr 8).toByte()
                if (bytes == 3) target[place++] = (value shr 16).toByte()
            }
        }
    }
}
