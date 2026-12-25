package app.backwater.audio

import java.io.File
import java.security.MessageDigest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

/** Each FLAC file carries a checksum of its sound, so there is no need for another decoder to compare with. */
class FlacDecoderTest {
    private class Recording(name: String) {
        val data = File("src/desktopTest/resources/audio/$name").readBytes()
        private val info = 8
        val sampleBits = (((data[info + 12].toInt() and 1) shl 4) or ((data[info + 13].toInt() and 0xf0) shr 4)) + 1
        val checksum = data.copyOfRange(info + 18, info + 34).toHex()

        /** Behind the last block with descriptions. */
        val start: Int = generateSequence(4) { place ->
            val isLast = data[place].toInt() and 0x80 != 0
            if (isLast) null else next(place)
        }.last().let(::next)

        private fun next(place: Int) = place + 4 + ((data[place + 1].toInt() and 0xff) shl 16) + ((data[place + 2].toInt() and 0xff) shl 8) + (data[place + 3].toInt() and 0xff)
    }

    private fun sound(name: String): String {
        val recording = Recording(name)
        val decoder = FlacDecoder(recording.sampleBits)
        val digest = MessageDigest.getInstance("MD5")
        val width = (recording.sampleBits + 7) / 8
        var place = recording.start
        while (place < recording.data.size) {
            val block = decoder.decode(recording.data, place)
            val bytes = ByteArray(block.size * block.channels.size * width)
            var at = 0
            for (index in 0 until block.size) for (channel in block.channels) repeat(width) { bytes[at++] = (channel[index] shr (8 * it)).toByte() }
            digest.update(bytes)
            place = block.end
        }
        assertEquals(recording.data.size, place)
        assertEquals(recording.checksum, digest.digest().toHex(), name)
        return recording.checksum
    }

    @Test
    fun soundIsWhatWentIn() {
        // The recordings of the other tests, 24 bits with unused ones, 8 bits, six channels, noise that cannot be packed, and each way to join two channels.
        val names = listOf("whole.flac", "a.flac", "b.flac", "b48.flac", "flac/hires.flac", "flac/eight.flac", "flac/six.flac", "flac/noise.flac", "flac/sides.flac")
        assertEquals(names.size, names.map(::sound).toSet().size)
    }

    @Test
    fun samplesComeOutWithSixteenBits() {
        val hires = Recording("flac/hires.flac").let { FlacDecoder(it.sampleBits).decode(it.data, it.start) }
        val shorts = hires.toShorts()
        assertEquals(hires.size * 2, shorts.size)
        for (index in 0 until hires.size) {
            assertEquals((hires.channels[0][index] shr 8).toShort(), shorts[index * 2])
            assertEquals((hires.channels[1][index] shr 8).toShort(), shorts[index * 2 + 1])
        }
        val eight = Recording("flac/eight.flac").let { FlacDecoder(it.sampleBits).decode(it.data, it.start) }
        assertEquals(eight.channels[0].map { (it shl 8).toShort() }, eight.toShorts().toList())
    }

    @Test
    fun damageIsReported() {
        val recording = Recording("whole.flac")
        val decoder = FlacDecoder(recording.sampleBits)
        assertFailsWith<FlacDecoder.BrokenFrame> { decoder.decode(recording.data, 0) }
        assertFailsWith<FlacDecoder.BrokenFrame> { decoder.decode(recording.data, recording.start, recording.start + 40) }
        // Whatever is in a frame, nothing but this one error comes out.
        val random = kotlin.random.Random(3)
        repeat(3_000) {
            val damaged = recording.data.copyOfRange(recording.start, recording.start + 12_000)
            repeat(3) { damaged[4 + random.nextInt(200)] = random.nextInt().toByte() }
            try {
                decoder.decode(damaged)
            } catch (_: FlacDecoder.BrokenFrame) {
            }
        }
    }

    private companion object {
        fun ByteArray.toHex() = joinToString("") { "%02x".format(it) }
    }
}
