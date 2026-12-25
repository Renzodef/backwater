package app.backwater.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import app.backwater.design.ProceduralCover
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okio.FileSystem
import okio.IOException
import okio.Path

enum class CoverDetail(val pixels: Int) { Thumbnail(160), Medium(480), Large(1200) }

/** Reads a picture and makes it no larger than it is needed. Null when it is not a picture. */
internal expect fun decodePicture(bytes: ByteArray, maxPixels: Int): ImageBitmap?

/** The covers: in memory while they are on the screen, on the device for later, and from the server the first time. */
class Covers(
    private val files: FileSystem,
    private val folder: Path,
    /** Covers of downloaded music. They stay and do not count towards the limit. */
    private val pinnedFolder: Path,
    private val fetcher: FileFetcher,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher,
) {
    /** The address of a cover for a number of pixels. Null when the server is out of reach. */
    var address: (String, Int) -> String? = { _, _ -> null }
    var limit: Long? = CoverLimit.Standard.bytes
        set(value) {
            field = value
            trim()
        }

    /** Another value means that covers have to be loaded again. */
    var revision by mutableIntStateOf(0)
        private set

    private val memory = LinkedHashMap<String, ImageBitmap>()
    private var memorySize = 0L
    private val loading = mutableMapOf<String, Deferred<ImageBitmap?>>()
    private val pinned = files.listOrNull(pinnedFolder).orEmpty().map { it.name }.toMutableSet()
    private var active = 0
    private val waiting = ArrayDeque<CompletableDeferred<Unit>>()
    private var writtenSinceTrim = 0L

    private fun name(id: String, detail: CoverDetail) = "${safeFileName(id)}-${detail.pixels}"

    fun cached(id: String, detail: CoverDetail): ImageBitmap? = memory[name(id, detail)]

    suspend fun load(id: String, detail: CoverDetail): ImageBitmap? {
        val name = name(id, detail)
        memory.remove(name)?.let {
            // The one used last goes to the end, so it is the last to leave.
            memory[name] = it
            return it
        }
        val job = loading[name] ?: scope.async(start = CoroutineStart.LAZY) {
            try {
                find(id, detail)?.also { keep(name, it) }
            } finally {
                loading.remove(name)
            }
        }.also { loading[name] = it }
        return job.await()
    }

    private fun keep(name: String, picture: ImageBitmap) {
        memory[name] = picture
        memorySize += picture.bytes
        while (memorySize > MEMORY && memory.size > 1) {
            val oldest = memory.keys.first()
            memorySize -= memory.remove(oldest)!!.bytes
        }
    }

    private val ImageBitmap.bytes: Long get() = width * height * 4L

    private suspend fun find(id: String, detail: CoverDetail): ImageBitmap? {
        if (id == Favorites.ID) return withContext(io) { ProceduralCover.favorites(detail.pixels) }
        if (id.startsWith(DEMO)) return withContext(io) { ProceduralCover.render(id, minOf(detail.pixels, 600)) }
        val file = file(id, detail) ?: return null
        return withContext(io) {
            val picture = try {
                decodePicture(files.read(file) { readByteArray() }, detail.pixels)
            } catch (_: IOException) {
                null
            }
            // What is not a picture is not kept, so the next look asks again.
            if (picture == null) files.discard(file)
            picture
        }
    }

    /** The file of a cover, fetched when it is not here yet. */
    suspend fun file(id: String, detail: CoverDetail): Path? {
        if (id == Favorites.ID || id.startsWith(DEMO)) return null
        val target = folder / name(id, detail)
        val stored = withContext(io) { listOf(target, pinnedFolder / name(id, CoverDetail.Large)).firstOrNull(files::exists) }
        if (stored != null) return stored
        return target.takeIf { fetch(id, detail, target) }?.also {
            writtenSinceTrim += withContext(io) { files.metadataOrNull(target)?.size ?: 0 }
            limit?.let { if (writtenSinceTrim > it / 20) trim() }
        }
    }

    private suspend fun fetch(id: String, detail: CoverDetail, target: Path): Boolean {
        if (active < AT_ONCE) {
            active++
        } else {
            val turn = CompletableDeferred<Unit>()
            waiting += turn
            turn.await()
        }
        try {
            // Navidrome prepares a few covers at a time and refuses requests beyond a short queue.
            for (pause in listOf(0, 1, 2, 4)) {
                delay(pause.seconds)
                val url = address(id, detail.pixels) ?: return false
                try {
                    withContext(io) {
                        files.createDirectories(target.parent!!)
                        val part = target.parent!! / (target.name + ".part")
                        fetcher.fetch(url, part) {}
                        files.atomicMove(part, target)
                    }
                    return true
                } catch (error: RefusedFileException) {
                    if (error.status !in BUSY) return false
                } catch (_: IOException) {
                    return false
                }
            }
            return false
        } finally {
            // The newest request goes first, because its cover is the one on the screen.
            waiting.removeLastOrNull()?.complete(Unit) ?: active--
        }
    }

    fun pin(id: String) {
        val name = name(id, CoverDetail.Large)
        if (id.startsWith(DEMO) || !pinned.add(name)) return
        scope.launch { if (!fetchPinned(id) || name !in pinned) forget(name) }
    }

    private suspend fun fetchPinned(id: String): Boolean = fetch(id, CoverDetail.Large, pinnedFolder / name(id, CoverDetail.Large))

    fun unpin(id: String) = forget(name(id, CoverDetail.Large))

    private fun forget(name: String) {
        pinned -= name
        scope.launch(io) { files.discard(pinnedFolder / name) }
    }

    suspend fun size(): Long = withContext(io) { files.sizeOf(folder) }

    suspend fun clear() {
        memory.clear()
        memorySize = 0
        withContext(io) { files.discard(folder) }
        revision++
    }

    private fun trim() {
        writtenSinceTrim = 0
        val limit = limit ?: return
        scope.launch(io) {
            val stored = files.listOrNull(folder).orEmpty().mapNotNull { path -> files.metadataOrNull(path)?.let { path to it } }.sortedBy { it.second.lastModifiedAtMillis }
            var total = stored.sumOf { it.second.size ?: 0 }
            for ((path, data) in stored) {
                if (total <= limit) break
                files.discard(path)
                total -= data.size ?: 0
            }
        }
    }

    companion object {
        const val DEMO = "demo:"
        private const val AT_ONCE = 4
        private const val MEMORY = 96L * 1024 * 1024
        private val BUSY = setOf(429, 502, 503, 504)
    }
}
