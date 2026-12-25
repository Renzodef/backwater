@file:androidx.annotation.OptIn(UnstableApi::class)

package app.backwater.audio

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.DataReader
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.TrackOutput
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Whether the phone turns FLAC into sound itself. Before Android 8.1 many cannot. */
internal val hasFlacDecoder: Boolean by lazy {
    try {
        MediaCodecUtil.getDecoderInfos(MimeTypes.AUDIO_FLAC, false, false).isNotEmpty()
    } catch (_: MediaCodecUtil.DecoderQueryException) {
        false
    }
}

/** Reads files as before, but FLAC leaves here as plain sound, which every phone can play. */
internal class FlacExtractors(private val base: ExtractorsFactory) : ExtractorsFactory {
    override fun createExtractors(): Array<Extractor> = base.createExtractors().map(::Reader).toTypedArray()

    override fun createExtractors(uri: Uri, responseHeaders: Map<String, List<String>>): Array<Extractor> =
        base.createExtractors(uri, responseHeaders).map(::Reader).toTypedArray()

    private class Reader(private val base: Extractor) : Extractor by base {
        override fun init(output: ExtractorOutput) = base.init(Output(output))
        override fun getSniffFailureDetails() = base.sniffFailureDetails
        override fun getUnderlyingImplementation(): Extractor = base.underlyingImplementation
    }

    private class Output(private val base: ExtractorOutput) : ExtractorOutput by base {
        private val tracks = mutableMapOf<Int, Track>()

        /** Asking twice for the same track gives the same answer. */
        override fun track(id: Int, type: Int): TrackOutput = tracks.getOrPut(id) { Track(base.track(id, type)) }
    }

    private class Track(private val base: TrackOutput) : TrackOutput {
        /** Null for everything that is not FLAC. */
        private var decoder: FlacDecoder? = null
        private var channels = 0
        /** What has come in and does not belong to a finished frame yet. */
        private var waiting = ByteArray(1 shl 15)
        private var count = 0

        override fun durationUs(durationUs: Long) = base.durationUs(durationUs)

        override fun format(format: Format) {
            if (format.sampleMimeType != MimeTypes.AUDIO_FLAC) {
                decoder = null
                return base.format(format)
            }
            decoder = FlacDecoder(sampleBits(format))
            channels = format.channelCount
            base.format(
                format.buildUpon().setSampleMimeType(MimeTypes.AUDIO_RAW).setPcmEncoding(C.ENCODING_PCM_16BIT)
                    .setCodecs(null).setInitializationData(null).setMaxInputSize(Format.NO_VALUE).build(),
            )
        }

        /** The description of the sound stands at the beginning of the file, with the size of a sample in the 13th and 14th byte. */
        private fun sampleBits(format: Format): Int {
            val start = format.initializationData.firstOrNull() ?: return 16
            // Before it there can be a mark and the head of the block.
            val from = if (start.size >= 42 && start[0] == 'f'.code.toByte() && start[1] == 'L'.code.toByte()) 8 else if (start.size >= 38) 4 else 0
            if (start.size < from + 14) return 16
            return (((start[from + 12].toInt() and 1) shl 4) or ((start[from + 13].toInt() and 0xf0) shr 4)) + 1
        }

        private fun makeRoom(length: Int) {
            if (count + length > waiting.size) waiting = waiting.copyOf(maxOf(waiting.size * 2, count + length))
        }

        override fun sampleData(input: DataReader, length: Int, allowEndOfInput: Boolean, sampleDataPart: Int): Int {
            if (decoder == null) return base.sampleData(input, length, allowEndOfInput, sampleDataPart)
            makeRoom(length)
            val read = input.read(waiting, count, length)
            if (read == C.RESULT_END_OF_INPUT) return if (allowEndOfInput) read else throw java.io.EOFException()
            count += read
            return read
        }

        override fun sampleData(data: ParsableByteArray, length: Int, sampleDataPart: Int) {
            if (decoder == null) return base.sampleData(data, length, sampleDataPart)
            makeRoom(length)
            data.readBytes(waiting, count, length)
            count += length
        }

        override fun sampleMetadata(timeUs: Long, flags: Int, size: Int, offset: Int, cryptoData: TrackOutput.CryptoData?) {
            val decoder = decoder ?: return base.sampleMetadata(timeUs, flags, size, offset, cryptoData)
            val end = count - offset
            val sound = try {
                decoder.decode(waiting, end - size, end).takeIf { it.channels.size == channels }?.toShorts()
            } catch (_: FlacDecoder.BrokenFrame) {
                // A damaged place in a file is skipped. It is not the end of the song.
                null
            }
            waiting.copyInto(waiting, 0, end, count)
            count = offset
            if (sound == null) return
            val bytes = ByteBuffer.allocate(sound.size * 2).order(ByteOrder.LITTLE_ENDIAN)
            bytes.asShortBuffer().put(sound)
            base.sampleData(ParsableByteArray(bytes.array()), bytes.capacity(), TrackOutput.SAMPLE_DATA_PART_MAIN)
            base.sampleMetadata(timeUs, flags, bytes.capacity(), 0, null)
        }
    }
}
