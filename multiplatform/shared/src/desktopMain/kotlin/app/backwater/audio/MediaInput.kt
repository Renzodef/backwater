package app.backwater.audio

import java.io.Closeable
import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.io.RandomAccessFile
import java.util.TreeMap
import kotlin.concurrent.thread
import kotlin.math.max
import kotlin.math.min
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request

/** The bytes of a song, from any place in it. */
interface MediaInput : Closeable {
    /** Negative when it is not known. */
    val size: Long

    /** Waits until there is something at this place. Returns -1 at the end. */
    fun read(position: Long, target: ByteArray, offset: Int, count: Int): Int

    /** Ends a read that is waiting, until [resume]. From any thread. */
    fun interrupt() = Unit

    fun resume() = Unit
}

class FileInput(file: File) : MediaInput {
    private val file = RandomAccessFile(file, "r")
    override val size: Long = this.file.length()

    override fun read(position: Long, target: ByteArray, offset: Int, count: Int): Int {
        file.seek(position)
        return file.read(target, offset, count)
    }

    override fun close() = file.close()
}

/** The server has the song, but does not send it. */
class RefusedException(message: String) : IOException(message)

/**
 * Reads a song while it arrives. What arrived is kept in a temporary file, so going back needs no
 * connection. Jumping ahead asks the server for that part first and fills the gap later.
 */
class StreamInput(private val client: OkHttpClient, private val url: String, folder: File) : MediaInput {
    private val file: File
    private val storage: RandomAccessFile
    // A plain object, because Kotlin has no wait and notify of its own.
    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
    private val lock = Object()
    /** The parts that are here: where they start, and where they end. */
    private val parts = TreeMap<Long, Long>()
    private var total = -1L
    private var hasRanges = true
    private var reader = 0L
    private var failure: IOException? = null
    private var isClosed = false
    private var isInterrupted = false
    private var isComplete = false
    private var call: Call? = null

    init {
        folder.mkdirs()
        file = File.createTempFile("stream", ".part", folder)
        storage = RandomAccessFile(file, "rw")
        thread(isDaemon = true, name = "Backwater stream") { fetch() }
    }

    override val size: Long
        get() = synchronized(lock) {
            while (total < 0 && !isComplete && failure == null && !isClosed && parts.isEmpty()) lock.wait(WAIT)
            total
        }

    override fun read(position: Long, target: ByteArray, offset: Int, count: Int): Int {
        synchronized(lock) {
            reader = position
            while (true) {
                if (isClosed || isInterrupted) throw InterruptedIOException("stopped")
                val end = endOfPart(position)
                if (end > position) {
                    val length = min(count.toLong(), end - position).toInt()
                    storage.seek(position)
                    storage.readFully(target, offset, length)
                    reader = position + length
                    return length
                }
                if ((total in 0..position) || (isComplete && total < 0)) return -1
                failure?.let { throw it }
                // A jump: the running answer would take too long to get there.
                if (hasRanges && total > 0 && !isNearFetch(position)) call?.cancel()
                lock.wait(WAIT)
            }
        }
        @Suppress("UNREACHABLE_CODE")
        return -1
    }

    override fun interrupt() = synchronized(lock) {
        isInterrupted = true
        lock.notifyAll()
    }

    override fun resume() = synchronized(lock) { isInterrupted = false }

    private var fetchPosition = 0L

    private fun isNearFetch(position: Long) = position >= fetchPosition && position - fetchPosition < NEAR

    private fun endOfPart(position: Long): Long = parts.floorEntry(position)?.value?.takeIf { it > position } ?: position

    /** The first place from [position] on that did not arrive yet. */
    private fun firstGap(position: Long): Long {
        var place = position
        while (true) place = parts.floorEntry(place)?.value?.takeIf { it > place } ?: return place
    }

    private fun add(from: Long, to: Long) {
        var start = from
        var end = to
        parts.floorEntry(from)?.let { if (it.value >= from) { start = it.key; end = max(end, it.value) } }
        while (true) {
            val next = parts.higherEntry(start) ?: break
            if (next.key > end) break
            end = max(end, next.value)
            parts.remove(next.key)
        }
        parts[start] = end
    }

    private fun fetch() {
        var attempts = 0
        while (true) {
            val from = synchronized(lock) {
                if (isClosed) return
                val wanted = firstGap(reader)
                val gap = if (total < 0 || wanted < total) wanted else firstGap(0)
                if (total in 0..gap) {
                    isComplete = true
                    lock.notifyAll()
                    return
                }
                fetchPosition = gap
                gap
            }
            try {
                val isDone = fetch(from)
                attempts = 0
                if (isDone) return
            } catch (error: RefusedException) {
                fail(error)
                return
            } catch (error: IOException) {
                val isJump = synchronized(lock) { !isClosed && hasRanges && total > 0 && !isNearFetch(reader) && endOfPart(reader) == reader }
                if (isJump) continue
                attempts++
                if (attempts > ATTEMPTS) {
                    fail(error)
                    return
                }
                Thread.sleep(300L * attempts)
            }
        }
    }

    /** Returns true when there is nothing left to fetch. */
    private fun fetch(from: Long): Boolean {
        val request = Request.Builder().url(url).apply { if (from > 0) header("Range", "bytes=$from-") }.build()
        val call = client.newCall(request)
        synchronized(lock) {
            if (isClosed) return true
            this.call = call
        }
        call.execute().use { response ->
            if (response.code == 416) throw RefusedException("The song is shorter than expected")
            if (!response.isSuccessful) throw if (response.code >= 500) IOException("HTTP ${response.code}") else RefusedException("HTTP ${response.code}")
            val type = response.header("Content-Type").orEmpty()
            // An error of the server is an answer with text in it.
            if (type.startsWith("application/json") || type.startsWith("text/")) throw RefusedException("Not a song: $type")
            var position = if (response.code == 206) from else 0L
            synchronized(lock) {
                if (response.code != 206 && from > 0) hasRanges = false
                val length = response.body.contentLength()
                // While the server converts, the length is only a guess.
                val isExact = url.contains("format=raw")
                if (isExact && length >= 0 && total < 0) total = position + length
                if (!isExact) hasRanges = false
            }
            val buffer = ByteArray(64 * 1024)
            val stream = response.body.byteStream()
            while (true) {
                val count = stream.read(buffer)
                synchronized(lock) {
                    if (isClosed) return true
                    if (count < 0) {
                        if (total < 0) total = position
                    } else {
                        storage.seek(position)
                        storage.write(buffer, 0, count)
                        add(position, position + count)
                        position += count
                        fetchPosition = position
                    }
                    lock.notifyAll()
                }
                if (count < 0) return false
                // Someone jumped back into a gap, or the part ahead is here already.
                val isElsewhere = synchronized(lock) {
                    hasRanges && total > 0 && (endOfPart(position) > position || (endOfPart(reader) == reader && !isNearFetch(reader) && reader < total))
                }
                if (isElsewhere) {
                    call.cancel()
                    return false
                }
            }
            @Suppress("UNREACHABLE_CODE")
            return false
        }
    }

    private fun fail(error: IOException) = synchronized(lock) {
        failure = error
        lock.notifyAll()
    }

    override fun close() {
        synchronized(lock) {
            if (isClosed) return
            isClosed = true
            call?.cancel()
            lock.notifyAll()
            storage.close()
        }
        file.delete()
    }

    private companion object {
        const val WAIT = 1000L
        const val NEAR = 512 * 1024
        const val ATTEMPTS = 4
    }
}
