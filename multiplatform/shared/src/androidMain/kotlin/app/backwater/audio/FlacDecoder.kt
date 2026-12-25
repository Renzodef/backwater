package app.backwater.audio

/**
 * Turns the frames of a FLAC file into sound. Android can only be relied on to do that since version 8.1.
 *
 * It follows RFC 9639. [sampleBits] is what the beginning of the file says, for frames that do not say it themselves.
 */
internal class FlacDecoder(private val sampleBits: Int) {
    /** The sound of one frame. [end] is the place behind it. */
    class Block(val channels: Array<LongArray>, val sampleBits: Int, val end: Int) {
        val size: Int get() = channels[0].size

        /** One channel beside the other, with the 16 bits that the rest of the app works with. */
        fun toShorts(): ShortArray {
            val count = channels.size
            val shift = sampleBits - 16
            return ShortArray(size * count) { index ->
                val sample = channels[index % count][index / count]
                (if (shift >= 0) sample shr shift else sample shl -shift).toShort()
            }
        }
    }

    class BrokenFrame(message: String) : Exception(message)

    fun decode(data: ByteArray, from: Int = 0, to: Int = data.size): Block {
        val bits = Bits(data, from, to)
        if (bits.read(15) != SYNC) throw BrokenFrame("This is no frame")
        bits.read(1)
        val sizeCode = bits.read(4).toInt()
        val rateCode = bits.read(4).toInt()
        val layout = bits.read(4).toInt()
        val depth = when (val code = bits.read(3).toInt()) {
            0 -> sampleBits
            1 -> 8
            2 -> 12
            4 -> 16
            5 -> 20
            6 -> 24
            7 -> 32
            else -> throw BrokenFrame("Unknown sample size $code")
        }
        bits.read(1)
        // The number of the frame, as long as its first byte says.
        val first = bits.read(8).toInt()
        repeat((first.inv() and 0xff).countLeadingZeroBits() - 24 - 1) { bits.read(8) }
        val size = when (sizeCode) {
            0 -> throw BrokenFrame("Unknown block size")
            1 -> 192
            in 2..5 -> 576 shl (sizeCode - 2)
            6 -> bits.read(8).toInt() + 1
            7 -> bits.read(16).toInt() + 1
            else -> 256 shl (sizeCode - 8)
        }
        when (rateCode) {
            12 -> bits.read(8)
            13, 14 -> bits.read(16)
        }
        bits.read(8)
        if (layout > MID_SIDE) throw BrokenFrame("Unknown channels")
        val channels = Array(if (layout < LEFT_SIDE) layout + 1 else 2) { channel ->
            // The difference between two channels needs one bit more.
            val isDifference = if (layout == SIDE_RIGHT) channel == 0 else layout >= LEFT_SIDE && channel == 1
            subframe(bits, size, if (isDifference) depth + 1 else depth)
        }
        if (layout >= LEFT_SIDE) join(channels[0], channels[1], layout)
        bits.align()
        bits.read(16)
        return Block(channels, depth, bits.place)
    }

    private fun join(first: LongArray, second: LongArray, layout: Int) {
        for (index in first.indices) {
            val a = first[index]
            val b = second[index]
            when (layout) {
                LEFT_SIDE -> second[index] = a - b
                SIDE_RIGHT -> first[index] = a + b
                else -> {
                    val sum = (a shl 1) or (b and 1)
                    first[index] = (sum + b) shr 1
                    second[index] = (sum - b) shr 1
                }
            }
        }
    }

    private fun subframe(bits: Bits, size: Int, depth: Int): LongArray {
        bits.read(1)
        val type = bits.read(6).toInt()
        val unused = if (bits.read(1) == 1L) bits.zeros() + 1 else 0
        val width = depth - unused
        if (width < 1) throw BrokenFrame("No bits are left")
        val samples = LongArray(size)
        when (type) {
            0 -> samples.fill(bits.signed(width))
            1 -> for (index in 0 until size) samples[index] = bits.signed(width)
            in 8..12 -> {
                val order = type - 8
                start(bits, samples, order, width)
                predict(samples, FIXED[order], 0)
            }
            in 32..63 -> {
                val order = type - 31
                if (order > size) throw BrokenFrame("The block is too short")
                for (index in 0 until order) samples[index] = bits.signed(width)
                val precision = bits.read(4).toInt() + 1
                val shift = bits.signed(5).toInt()
                if (precision == 16 || shift < 0) throw BrokenFrame("Unknown prediction")
                val factors = LongArray(order) { bits.signed(precision) }
                residual(bits, samples, order)
                predict(samples, factors, shift)
            }
            else -> throw BrokenFrame("Unknown subframe $type")
        }
        if (unused > 0) for (index in samples.indices) samples[index] = samples[index] shl unused
        return samples
    }

    private fun start(bits: Bits, samples: LongArray, order: Int, width: Int) {
        if (order > samples.size) throw BrokenFrame("The block is too short")
        for (index in 0 until order) samples[index] = bits.signed(width)
        residual(bits, samples, order)
    }

    /** What was guessed from the samples before, plus how far the guess was off. */
    private fun predict(samples: LongArray, factors: LongArray, shift: Int) {
        for (index in factors.size until samples.size) {
            var sum = 0L
            for (back in factors.indices) sum += factors[back] * samples[index - 1 - back]
            samples[index] += sum shr shift
        }
    }

    private fun residual(bits: Bits, samples: LongArray, order: Int) {
        val width = when (bits.read(2).toInt()) {
            0 -> 4
            1 -> 5
            else -> throw BrokenFrame("Unknown residual")
        }
        val parts = 1 shl bits.read(4).toInt()
        val length = samples.size / parts
        if (length * parts != samples.size || length < order) throw BrokenFrame("Unknown parts")
        var index = order
        for (part in 1..parts) {
            val end = part * length
            val factor = bits.read(width).toInt()
            if (factor == (1 shl width) - 1) {
                val plain = bits.read(5).toInt()
                while (index < end) samples[index++] = bits.signed(plain)
            } else {
                while (index < end) {
                    val value = (bits.zeros().toLong() shl factor) or bits.read(factor)
                    samples[index++] = (value ushr 1) xor -(value and 1)
                }
            }
        }
    }

    /** Reads up to 33 bits at once, the highest first. */
    private class Bits(private val data: ByteArray, private var next: Int, private val end: Int) {
        private var store = 0L
        private var count = 0

        private fun fill() {
            while (count <= 56 && next < end) {
                store = store or ((data[next++].toLong() and 0xff) shl (56 - count))
                count += 8
            }
        }

        fun read(bits: Int): Long {
            if (bits == 0) return 0
            if (count < bits) fill()
            if (count < bits) throw BrokenFrame("The frame ends too early")
            val value = store ushr (64 - bits)
            store = store shl bits
            count -= bits
            return value
        }

        fun signed(bits: Int): Long = if (bits == 0) 0 else (read(bits) shl (64 - bits)) shr (64 - bits)

        /** How many zeros there are before the next one, which is skipped. */
        fun zeros(): Int {
            var zeros = 0
            while (true) {
                if (count == 0) fill()
                if (count == 0) throw BrokenFrame("The frame ends too early")
                val here = store.countLeadingZeroBits()
                if (here < count) {
                    // In two steps, because a shift by 64 does nothing.
                    store = store shl here shl 1
                    count -= here + 1
                    return zeros + here
                }
                zeros += count
                store = 0
                count = 0
            }
        }

        fun align() {
            read(count % 8)
        }

        val place: Int get() = next - count / 8
    }

    private companion object {
        /** Fourteen bits that begin each frame, and one that is always zero. */
        const val SYNC = 0b111111111111100L
        const val LEFT_SIDE = 8
        const val SIDE_RIGHT = 9
        const val MID_SIDE = 10
        val FIXED = arrayOf(longArrayOf(), longArrayOf(1), longArrayOf(2, -1), longArrayOf(3, -3, 1), longArrayOf(4, -6, 4, -1))
    }
}
