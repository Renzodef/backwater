package app.backwater.app

import app.backwater.core.BackwaterJson
import app.backwater.core.stableHash
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import okio.FileSystem
import okio.IOException
import okio.Path

/** A name that every file system accepts, and that is different for every key. */
internal fun safeFileName(key: String): String =
    key.map { if (it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9') it else '_' }.joinToString("").takeLast(80) + "-" + stableHash(key).toString(36)

/** Values that are kept as small files. A file is either the old one or the new one, never half of it. */
class Store(private val files: FileSystem, private val folder: Path, private val io: CoroutineDispatcher) {
    /** Taken before the work moves to another thread. Values are written in the order in which they were given, so the last one stays. */
    private val lock = Mutex()

    private fun path(key: String): Path = folder / (safeFileName(key) + ".json")

    suspend fun <Value> read(key: String, serializer: KSerializer<Value>): Value? = withContext(io) { readNow(key, serializer) }

    /** For the few values that the first screen depends on. */
    fun <Value> readNow(key: String, serializer: KSerializer<Value>): Value? = try {
        BackwaterJson.decodeFromString(serializer, files.read(path(key)) { readUtf8() })
    } catch (_: IOException) {
        null
    } catch (_: IllegalArgumentException) {
        // What an older or broken file says is not worth stopping for.
        null
    }

    suspend fun <Value> write(key: String, serializer: KSerializer<Value>, value: Value) = lock.withLock {
        withContext(io) {
            try {
                files.createDirectories(folder)
                val target = path(key)
                val fresh = folder / (target.name + ".new")
                files.write(fresh) { writeUtf8(BackwaterJson.encodeToString(serializer, value)) }
                files.atomicMove(fresh, target)
            } catch (_: IOException) {
                // A full disk must not stop the music. The next change tries again.
            }
        }
    }

    suspend fun remove(key: String) = lock.withLock { withContext(io) { files.discard(path(key)) } }

    suspend fun clear() = lock.withLock { withContext(io) { files.discard(folder) } }

    suspend fun size(): Long = withContext(io) { files.sizeOf(folder) }
}

/** Deletes a file or a folder. What cannot be deleted now is only a little space. */
internal fun FileSystem.discard(path: Path) {
    try {
        deleteRecursively(path, mustExist = false)
    } catch (_: IOException) {
    }
}

internal fun FileSystem.sizeOf(folder: Path): Long =
    listOrNull(folder).orEmpty().sumOf { path -> metadataOrNull(path)?.let { if (it.isDirectory) sizeOf(path) else it.size ?: 0 } ?: 0 }
