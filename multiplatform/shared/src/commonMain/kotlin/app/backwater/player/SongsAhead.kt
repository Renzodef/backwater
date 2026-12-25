package app.backwater.player

import app.backwater.app.FileFetcher
import app.backwater.app.RefusedFileException
import app.backwater.app.discard
import app.backwater.app.safeFileName
import app.backwater.app.sizeOf
import app.backwater.core.Song
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okio.FileSystem
import okio.IOException
import okio.Path

/**
 * Keeps the next songs of the queue on the device for a while. The join between two songs never waits
 * for the network, and the music goes on where there is no signal.
 */
class SongsAhead(
    private val folder: Path,
    private val files: FileSystem,
    private val fetcher: FileFetcher,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher,
    private val time: TimeSource = TimeSource.Monotonic,
    /** Where to get a song, and what kind of file it will be. Null when it is on the device already or out of reach. */
    private val source: (Song) -> Source?,
    private val onReady: (Song) -> Unit,
) {
    data class Source(val url: String, val extension: String)

    private val ready = files.listOrNull(folder).orEmpty().filter { !it.name.endsWith(PART) }.associateBy { it.name.substringBeforeLast('.') }.toMutableMap()
    private var wanted = listOf<Song>()
    private var loading: Pair<String, Job>? = null
    private val failures = mutableMapOf<String, Int>()
    /** Nothing is asked before this moment, because the server did not answer. */
    private var pauseUntil: TimeMark? = null

    fun file(song: Song): Path? = ready[safeFileName(song.id)]?.takeIf(files::exists)

    /** Fetches these songs one at a time, in order, and lets go of every one that is in neither list. */
    fun keep(songs: List<Song>, recent: List<Song>) {
        wanted = songs.distinctBy { it.id }
        val kept = (songs + recent).map { safeFileName(it.id) }.toSet()
        for (name in ready.keys.toList()) if (name !in kept) delete(ready.remove(name))
        loading?.let { (id, job) ->
            if (songs.none { it.id == id }) {
                job.cancel()
                loading = null
            }
        }
        fetchNext()
    }

    /** The connection is back, so there is no reason to wait any longer. */
    fun connectionReturned() {
        pauseUntil = null
        fetchNext()
    }

    /** A file that does not play is not used again. */
    fun discard(song: Song) {
        val file = ready.remove(safeFileName(song.id)) ?: return
        failures[song.id] = 2
        delete(file)
    }

    fun clear() {
        loading?.second?.cancel()
        loading = null
        wanted = emptyList()
        failures.clear()
        ready.clear()
        scope.launch(io) { files.discard(folder) }
    }

    private fun delete(file: Path?) {
        if (file != null) scope.launch(io) { files.discard(file) }
    }

    private fun fetchNext() {
        if (loading != null || pauseUntil?.hasNotPassedNow() == true) return
        for (song in wanted) {
            if (file(song) != null || (failures[song.id] ?: 0) >= 2) continue
            val source = source(song) ?: continue
            loading = song.id to scope.launch { fetch(song, source) }
            return
        }
    }

    private suspend fun fetch(song: Song, source: Source) {
        val name = safeFileName(song.id)
        val target = folder / "$name.${source.extension}"
        val part = folder / "$name$PART"
        var hasRoom = true
        try {
            withContext(io) {
                hasRoom = files.sizeOf(folder) < LIMIT
                if (hasRoom) {
                    files.createDirectories(folder)
                    fetcher.fetch(source.url, part) {}
                    files.atomicMove(part, target)
                }
            }
            loading = null
            if (!hasRoom) return
            ready[name] = target
            onReady(song)
        } catch (_: RefusedFileException) {
            loading = null
            failures[song.id] = (failures[song.id] ?: 0) + 1
        } catch (_: IOException) {
            // Out of reach, most likely. The player asks again while the music plays.
            loading = null
            pauseUntil = time.markNow() + 20.seconds
            return
        }
        fetchNext()
    }

    companion object {
        const val COUNT = 10
        /** About ten songs without compression. Nothing more is fetched above this. */
        const val LIMIT = 800_000_000L
        private const val PART = ".part"
    }
}
