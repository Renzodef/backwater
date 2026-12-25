@file:androidx.annotation.OptIn(UnstableApi::class)

package app.backwater.audio

import android.content.Context
import android.os.Handler
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.Timeline
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.MediaSource
import java.nio.ByteBuffer
import java.util.TreeMap
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.roundToInt

/**
 * The equalizer and the volume of each song, between the decoder and the output of the system.
 *
 * Songs come through here one behind the other, so the volume changes at the exact sample where the next
 * one begins, and the filters keep their memory over the join.
 */
class SoundProcessor : BaseAudioProcessor() {
    // Set by the main thread.
    @Volatile var equalizer = Equalizer()
    val volumes: MutableMap<String, Float> = ConcurrentHashMap()
    /** Gets everything that goes to the output, for tests. */
    @Volatile var tap: ((samples: ShortArray, rate: Int) -> Unit)? = null

    // All of this belongs to the thread that plays.
    private val starts = TreeMap<Long, String>()
    private var item: String? = null
    private var itemInFilter: String? = null
    private var filter: EqualizerFilter? = null
    private var rate = 0
    private var channels = 0
    private var resampler: Resampler? = null
    /** What the output of the system was opened with. Null while it is closed. */
    private var open: AudioProcessor.AudioFormat? = null
    private var shorts = ShortArray(0)
    private var floats = FloatArray(0)
    private var converted = FloatArray(0)
    private var forgets = false

    /** From this moment on the sound belongs to another song. */
    internal fun begins(time: Long, item: String?) {
        starts.tailMap(time, true).clear()
        if (item != null) starts[time] = item
    }

    internal fun clearItems() = starts.clear()

    internal fun enter(time: Long) {
        starts.floorEntry(time)?.let { item = it.value }
    }

    /** What comes next does not follow what was there, because someone moved to another place. */
    internal fun forget() {
        forgets = true
    }

    /** Sound has gone to the output, which stays as it is from now on. */
    internal fun opened() {
        open = outputAudioFormat
    }

    internal fun closed() {
        open = null
    }

    /**
     * A song that follows another one comes out in the format of that one. The output of the system can only be
     * changed by closing it, and that would be heard as a gap.
     */
    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        // Always in between, because the equalizer can be turned on at any time.
        return open?.takeIf { joins(inputAudioFormat, it) } ?: inputAudioFormat
    }

    private fun joins(song: AudioProcessor.AudioFormat, open: AudioProcessor.AudioFormat): Boolean {
        val hasRoom = song.channelCount == open.channelCount || (song.channelCount == 1 && open.channelCount == 2)
        // After an old recording with few samples, music would sound dull. There the short gap is better.
        val isGood = open.sampleRate >= GOOD_RATE || song.sampleRate <= open.sampleRate
        return hasRoom && isGood && (song.sampleRate == open.sampleRate || Resampler.canConvert(song.sampleRate, open.sampleRate))
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        val format = outputAudioFormat
        if (filter == null || format.sampleRate != rate || format.channelCount != channels) {
            rate = format.sampleRate
            channels = format.channelCount
            filter = if (rate > 0 && channels > 0) EqualizerFilter(rate, channels).also { it.set(equalizer, immediately = true) } else null
            itemInFilter = null
        } else if (forgets) {
            filter?.reset()
        }
        forgets = false
        val song = inputAudioFormat
        resampler = if (song.sampleRate == rate || rate <= 0) null else Resampler(song.sampleRate, rate, song.channelCount)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val size = inputBuffer.remaining()
        if (size == 0) return
        val filter = filter ?: return Unit.also { replaceOutputBuffer(size).put(inputBuffer).flip() }
        filter.set(equalizer)
        filter.setVolume(item?.let(volumes::get) ?: 1f, immediately = item != itemInFilter)
        itemInFilter = item
        val count = size / 2
        if (shorts.size < count) shorts = ShortArray(count)
        if (filter.changesNothing && inputAudioFormat == outputAudioFormat) {
            val output = replaceOutputBuffer(size)
            tap?.let { inputBuffer.asShortBuffer().get(shorts, 0, count) }
            output.put(inputBuffer)
            output.flip()
            tap?.invoke(shorts.copyOf(count), rate)
            return
        }
        if (floats.size < count) floats = FloatArray(count)
        inputBuffer.asShortBuffer().get(shorts, 0, count)
        inputBuffer.position(inputBuffer.limit())
        for (index in 0 until count) floats[index] = shorts[index] / 32768f
        val frames = count / inputAudioFormat.channelCount
        val resampler = resampler ?: return finish(floats, frames, filter)
        val room = resampler.room(frames)
        if (converted.size < room) converted = FloatArray(room)
        finish(converted, resampler.process(floats, frames, converted), filter)
    }

    /** The last samples of a song wait in the resampler for the ones that never come. */
    override fun onQueueEndOfStream() {
        val resampler = resampler ?: return
        val filter = filter ?: return
        val rest = FloatArray(resampler.room(0))
        finish(rest, resampler.drain(rest), filter)
    }

    private fun finish(samples: FloatArray, frames: Int, filter: EqualizerFilter) {
        if (frames == 0) return
        var sound = samples
        if (inputAudioFormat.channelCount < channels) {
            sound = FloatArray(frames * channels) { samples[it / channels] }
        }
        if (!filter.changesNothing) filter.process(sound, 0, frames)
        val count = frames * channels
        if (shorts.size < count) shorts = ShortArray(count)
        for (index in 0 until count) shorts[index] = (sound[index] * 32768f).roundToInt().coerceIn(-32768, 32767).toShort()
        val output = replaceOutputBuffer(count * 2)
        output.asShortBuffer().put(shorts, 0, count)
        output.position(count * 2)
        output.flip()
        tap?.invoke(shorts.copyOf(count), rate)
    }

    private companion object {
        const val GOOD_RATE = 44_100
    }
}

/** Tells the processor which song the sound belongs to that is on its way to the output. */
internal class SoundRenderers(context: Context, private val sound: SoundProcessor) : DefaultRenderersFactory(context) {
    override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioOutputPlaybackParams: Boolean): AudioSink =
        object : ForwardingAudioSink(DefaultAudioSink.Builder(context).setAudioProcessors(arrayOf(sound)).build()) {
            override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
                sound.enter(presentationTimeUs)
                return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount).also { sound.opened() }
            }

            override fun flush() {
                sound.forget()
                super.flush()
                sound.closed()
            }

            override fun reset() {
                super.reset()
                sound.closed()
            }
        }

    override fun buildAudioRenderers(
        context: Context, extensionRendererMode: Int, mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean,
        audioSink: AudioSink, eventHandler: Handler, eventListener: AudioRendererEventListener, out: ArrayList<Renderer>,
    ) {
        out += SoundRenderer(context, codecAdapterFactory, mediaCodecSelector, enableDecoderFallback, eventHandler, eventListener, audioSink, sound)
    }

    // This app has no pictures that move and no subtitles.
    override fun buildVideoRenderers(
        context: Context, extensionRendererMode: Int, mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean,
        eventHandler: Handler, eventListener: androidx.media3.exoplayer.video.VideoRendererEventListener, allowedVideoJoiningTimeMs: Long, out: ArrayList<Renderer>,
    ) = Unit
}

private class SoundRenderer(
    context: Context, adapters: MediaCodecAdapter.Factory, selector: MediaCodecSelector, hasFallback: Boolean, handler: Handler,
    listener: AudioRendererEventListener, sink: AudioSink, private val sound: SoundProcessor,
) : MediaCodecAudioRenderer(context, adapters, selector, hasFallback, handler, listener, sink) {
    override fun onStreamChanged(formats: Array<Format>, startPositionUs: Long, offsetUs: Long, mediaPeriodId: MediaSource.MediaPeriodId) {
        super.onStreamChanged(formats, startPositionUs, offsetUs, mediaPeriodId)
        val songs = timeline
        val place = songs.getIndexOfPeriod(mediaPeriodId.periodUid)
        val item = if (place == C.INDEX_UNSET) null else songs.getWindow(songs.getPeriod(place, Timeline.Period()).windowIndex, Timeline.Window()).mediaItem.mediaId
        sound.begins(offsetUs, item)
    }

    override fun onDisabled() {
        sound.clearItems()
        super.onDisabled()
    }
}
