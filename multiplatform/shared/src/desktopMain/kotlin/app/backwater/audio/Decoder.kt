package app.backwater.audio

import java.io.Closeable
import java.io.IOException
import kotlin.math.min
import kotlin.math.roundToLong
import org.bytedeco.ffmpeg.avcodec.AVCodecContext
import org.bytedeco.ffmpeg.avcodec.AVPacket
import org.bytedeco.ffmpeg.avformat.AVFormatContext
import org.bytedeco.ffmpeg.avformat.AVIOContext
import org.bytedeco.ffmpeg.avformat.AVStream
import org.bytedeco.ffmpeg.avformat.Read_packet_Pointer_BytePointer_int
import org.bytedeco.ffmpeg.avformat.Seek_Pointer_long_int
import org.bytedeco.ffmpeg.avutil.AVChannelLayout
import org.bytedeco.ffmpeg.avutil.AVDictionary
import org.bytedeco.ffmpeg.avutil.AVFrame
import org.bytedeco.ffmpeg.global.avcodec
import org.bytedeco.ffmpeg.global.avformat
import org.bytedeco.ffmpeg.global.avutil
import org.bytedeco.ffmpeg.global.swresample
import org.bytedeco.ffmpeg.swresample.SwrContext
import org.bytedeco.javacpp.BytePointer
import org.bytedeco.javacpp.FloatPointer
import org.bytedeco.javacpp.Pointer
import org.bytedeco.javacpp.PointerPointer

class UnreadableException(message: String) : IOException(message)

/**
 * Turns a song into stereo samples. Players add silence before and after a song when they make an MP3 or an AAC
 * file, and write down how much. That silence is left out here, so an album sounds as it was recorded.
 */
class Decoder(private val input: MediaInput, outputRate: Int? = null) : Closeable {
    private var format: AVFormatContext? = null
    private var io: AVIOContext? = null
    private var codec: AVCodecContext? = null
    private var converter: SwrContext? = null
    private val packet: AVPacket = avcodec.av_packet_alloc()
    private val frame: AVFrame = avutil.av_frame_alloc()
    private val stream: AVStream
    private val channels: Int

    /** The rate of the file itself. */
    val sourceRate: Int
    /** The rate of the samples that come out. */
    val rate: Int
    val duration: Double?

    /** Where the song ends, in samples of the file. Null when the file does not say. */
    private val lastSample: Long?
    private var problem: IOException? = null
    /** The next byte FFmpeg reads. Not called position, because every native pointer has one of its own. */
    private var nextByte = 0L

    private var samples = FloatArray(0)
    private var from = 0
    private var available = 0
    private var skipUntil = -1L
    private var isInputDone = false
    private var isFlushed = false
    private var converted: FloatPointer? = null
    private var convertedFrames = 0

    private var isMp4 = false

    // These have to live as long as the native code can call them.
    private val readCallback = object : Read_packet_Pointer_BytePointer_int() {
        private val bytes = ByteArray(BUFFER)

        override fun call(opaque: Pointer?, target: BytePointer, count: Int): Int = try {
            val read = input.read(nextByte, bytes, 0, min(count, bytes.size))
            if (read <= 0) {
                avutil.AVERROR_EOF()
            } else {
                target.put(bytes, 0, read)
                if (nextByte == 0L && read >= 8) isMp4 = String(bytes, 4, 4, Charsets.ISO_8859_1) == "ftyp"
                nextByte += read
                read
            }
        } catch (error: IOException) {
            problem = error
            avutil.AVERROR_EXIT()
        }
    }

    private val seekCallback = object : Seek_Pointer_long_int() {
        override fun call(opaque: Pointer?, offset: Long, whence: Int): Long = when (whence and avformat.AVSEEK_FORCE.inv()) {
            // Zero stands for unknown. After an error the reader of MP3 would take the end of the song for a mistake and play it with a gap.
            avformat.AVSEEK_SIZE -> if (isMp4) input.size else maxOf(0, input.size)
            0 -> { nextByte = offset; nextByte }
            1 -> { nextByte += offset; nextByte }
            2 -> if (input.size < 0) -1 else { nextByte = input.size + offset; nextByte }
            else -> -1
        }
    }

    init {
        avutil.av_log_set_level(avutil.AV_LOG_FATAL)
        try {
            val memory = BytePointer(avutil.av_malloc(BUFFER.toLong())).capacity(BUFFER.toLong())
            io = avformat.avio_alloc_context(memory, BUFFER, 0, null, readCallback, null, seekCallback)
            val opened = avformat.avformat_alloc_context().pb(io)
            opened.flags(opened.flags() or AVFormatContext.AVFMT_FLAG_CUSTOM_IO)
            format = opened
            check(avformat.avformat_open_input(opened, null as BytePointer?, null, null as AVDictionary?)) { format = null }
            check(avformat.avformat_find_stream_info(opened, null as PointerPointer<*>?))
            val index = avformat.av_find_best_stream(opened, avutil.AVMEDIA_TYPE_AUDIO, -1, -1, null as PointerPointer<*>?, 0)
            check(index)
            stream = opened.streams(index)
            // The cover is a stream too. Nobody needs to read it.
            for (other in 0 until opened.nb_streams()) if (other != index) opened.streams(other).discard(avcodec.AVDISCARD_ALL)
            val decoder = avcodec.avcodec_find_decoder(stream.codecpar().codec_id()) ?: throw UnreadableException("Unknown kind of file")
            val context = avcodec.avcodec_alloc_context3(decoder)
            codec = context
            check(avcodec.avcodec_parameters_to_context(context, stream.codecpar()))
            context.pkt_timebase(stream.time_base())
            check(avcodec.avcodec_open2(context, decoder, null as AVDictionary?))
            sourceRate = context.sample_rate()
            if (sourceRate <= 0) throw UnreadableException("No sound")
            channels = min(2, context.ch_layout().nb_channels())
            rate = outputRate ?: sourceRate
            lastSample = endOfSong()
            val seconds = if (stream.duration() > 0) stream.duration() * avutil.av_q2d(stream.time_base()) else opened.duration() / avutil.AV_TIME_BASE.toDouble()
            duration = lastSample?.let { it.toDouble() / sourceRate } ?: seconds.takeIf { it > 0 }
        } catch (error: Throwable) {
            free()
            throw error
        }
    }

    /** MP3 and FLAC say it themselves, and FFmpeg listens. For an MP4 file the end has to be worked out. */
    private fun endOfSong(): Long? {
        val name = format?.iformat()?.name()?.string.orEmpty()
        if (!name.contains("mp4")) return null
        for (dictionary in listOf(stream.metadata(), format?.metadata())) {
            val entry = avutil.av_dict_get(dictionary, "iTunSMPB", null, 0) ?: continue
            val fields = entry.value().string.trim().split(' ')
            fields.getOrNull(3)?.toLongOrNull(16)?.takeIf { it > 0 }?.let { return it }
        }
        if (stream.duration() <= 0) return null
        val start = stream.start_time().takeIf { it != avutil.AV_NOPTS_VALUE } ?: 0
        return ((stream.duration() - maxOf(0, start)) * avutil.av_q2d(stream.time_base()) * sourceRate).roundToLong()
    }

    private inline fun check(result: Int, onFailure: () -> Unit = {}) {
        if (result >= 0) return
        onFailure()
        throw problem ?: UnreadableException(describe(result))
    }

    private fun describe(result: Int): String = BytePointer(256).use { text ->
        avutil.av_strerror(result, text, 256)
        text.getString().substringBefore('\u0000')
    }

    /** Ends a read that waits for the network. The next [seek] makes it work again. From any thread. */
    fun interrupt() = input.interrupt()

    /** Fills [target] with left and right samples. Returns fewer frames than asked for only at the end, and -1 after it. */
    fun read(target: FloatArray, offset: Int, frames: Int): Int {
        var done = 0
        while (done < frames) {
            if (available == 0 && !decode()) break
            val count = min(frames - done, available)
            samples.copyInto(target, offset + done * 2, from * 2, (from + count) * 2)
            from += count
            available -= count
            done += count
        }
        return if (done == 0) -1 else done
    }

    /** The next sound is the one at this second. */
    fun seek(seconds: Double) {
        val sample = (seconds.coerceAtLeast(0.0) * sourceRate).roundToLong()
        val timestamp = maxOf(0, stream.start_time().takeIf { it != avutil.AV_NOPTS_VALUE } ?: 0) + (sample / (avutil.av_q2d(stream.time_base()) * sourceRate)).toLong()
        problem = null
        input.resume()
        var result = avformat.av_seek_frame(format, stream.index(), timestamp, avformat.AVSEEK_FLAG_BACKWARD)
        // Some files have no way to find a place. Then the song is read from its start, which takes a moment longer.
        if (result < 0 && problem == null) result = avformat.av_seek_frame(format, -1, 0, avformat.AVSEEK_FLAG_BYTE)
        if (result < 0) throw problem ?: UnreadableException("Cannot go to $timestamp: ${describe(result)}")
        avcodec.avcodec_flush_buffers(codec)
        converter?.let { swresample.swr_free(it) }
        converter = null
        available = 0
        from = 0
        isInputDone = false
        isFlushed = false
        skipUntil = sample
    }

    private fun decode(): Boolean {
        while (true) {
            if (isFlushed) return false
            val result = avcodec.avcodec_receive_frame(codec, frame)
            when {
                result >= 0 -> {
                    val isUseful = convert()
                    avutil.av_frame_unref(frame)
                    if (isUseful) return true
                }
                result == avutil.AVERROR_EAGAIN() -> feed()
                result == avutil.AVERROR_EOF() -> {
                    isFlushed = true
                    return drain()
                }
                else -> check(result)
            }
        }
    }

    private fun feed() {
        if (isInputDone) return
        while (true) {
            val result = avformat.av_read_frame(format, packet)
            if (result < 0) {
                problem?.let { throw it }
                isInputDone = true
                avcodec.avcodec_send_packet(codec, null)
                return
            }
            val isSound = packet.stream_index() == stream.index()
            // A damaged part is left out, the song goes on.
            if (isSound) avcodec.avcodec_send_packet(codec, packet)
            avcodec.av_packet_unref(packet)
            if (isSound) return
        }
    }

    /** Samples of the file that were decoded, whether they were used or not. */
    private var decodedUntil = 0L

    private fun convert(): Boolean {
        var count = frame.nb_samples()
        if (count == 0) return false
        val time = frame.best_effort_timestamp()
        val start = if (time == avutil.AV_NOPTS_VALUE) decodedUntil else {
            val first = maxOf(0, stream.start_time().takeIf { it != avutil.AV_NOPTS_VALUE } ?: 0)
            ((time - first) * avutil.av_q2d(stream.time_base()) * sourceRate).roundToLong()
        }
        decodedUntil = start + count
        var skip = 0
        if (skipUntil >= 0) {
            skip = (skipUntil - start).coerceIn(0, count.toLong()).toInt()
            if (skip == count) return false
            skipUntil = -1
        }
        lastSample?.let { count = min(count.toLong(), it - start).coerceAtLeast(0).toInt() }
        if (count <= skip) return false
        val converter = converter ?: open().also { converter = it }
        val room = swresample.swr_get_out_samples(converter, count)
        reserve(room)
        val out = PointerPointer<Pointer>(1).put(0, converted)
        val got = swresample.swr_convert(converter, out, room, frame.extended_data(), count)
        check(got)
        // Leaving out samples at the start of a converted piece is exact when the rate stays the same, which is the rule.
        val skipped = if (rate == sourceRate) skip else (skip.toLong() * rate / sourceRate).toInt()
        return take(got, min(skipped, got))
    }

    private fun drain(): Boolean {
        val converter = converter ?: return false
        if (rate == sourceRate) return false
        val room = swresample.swr_get_out_samples(converter, 0)
        if (room <= 0) return false
        reserve(room)
        val got = swresample.swr_convert(converter, PointerPointer<Pointer>(1).put(0, converted), room, null as PointerPointer<*>?, 0)
        return got > 0 && take(got, 0)
    }

    private fun take(count: Int, skip: Int): Boolean {
        val pointer = converted ?: return false
        if (samples.size < count * 2) samples = FloatArray(count * 2)
        if (channels == 2) {
            pointer.position(0).get(samples, 0, count * 2)
        } else {
            pointer.position(0).get(samples, 0, count)
            for (index in count - 1 downTo 0) {
                samples[index * 2 + 1] = samples[index]
                samples[index * 2] = samples[index]
            }
        }
        from = skip
        available = count - skip
        return available > 0
    }

    private fun reserve(frames: Int) {
        if (frames <= convertedFrames) return
        converted?.close()
        convertedFrames = frames + 1024
        converted = FloatPointer(convertedFrames.toLong() * channels)
    }

    private fun open(): SwrContext {
        val layout = AVChannelLayout()
        avutil.av_channel_layout_default(layout, channels)
        val context = SwrContext(null as Pointer?)
        check(
            swresample.swr_alloc_set_opts2(
                context, layout, avutil.AV_SAMPLE_FMT_FLT, rate, frame.ch_layout(), frame.format(), frame.sample_rate(), 0, null,
            ),
        )
        check(swresample.swr_init(context))
        return context
    }

    private fun free() {
        converter?.let { swresample.swr_free(it) }
        converter = null
        codec?.let { avcodec.avcodec_free_context(it) }
        codec = null
        avcodec.av_packet_free(packet)
        avutil.av_frame_free(frame)
        format?.let { avformat.avformat_close_input(it) }
        format = null
        io?.let {
            avutil.av_free(it.buffer())
            avformat.avio_context_free(it)
        }
        io = null
        converted?.close()
        converted = null
        readCallback.close()
        seekCallback.close()
        input.close()
    }

    private var isClosed = false

    override fun close() {
        if (isClosed) return
        isClosed = true
        free()
    }

    private companion object {
        const val BUFFER = 32 * 1024
    }
}
