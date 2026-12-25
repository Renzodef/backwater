package app.backwater.app

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.backwater.core.Album
import app.backwater.core.AlbumDetail
import app.backwater.core.Artist
import app.backwater.core.DownloadIndex
import app.backwater.core.DownloadedSong
import app.backwater.core.Playlist
import app.backwater.core.PlaylistDetail
import app.backwater.core.Song
import kotlin.math.abs
import kotlin.time.Clock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.builtins.ListSerializer
import okio.FileSystem
import okio.IOException
import okio.Path

sealed interface DownloadState {
    data object None : DownloadState
    data object Waiting : DownloadState
    data class Loading(val progress: Float) : DownloadState
    data object Done : DownloadState
    data object Failed : DownloadState
}

/** Keeps songs on the device. Three arrive at a time, and what is not finished goes on when the app opens again. */
class DownloadManager(
    private val store: Store,
    private val folder: Path,
    private val files: FileSystem,
    private val fetcher: FileFetcher,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher,
) {
    data class Source(val url: String, val extension: String, val isConverted: Boolean)

    var index by mutableStateOf(DownloadIndex())
        private set
    /** Between 0 and 1 for the songs that arrive or wait. */
    val progress = mutableStateMapOf<String, Float>()
    var failed by mutableStateOf(emptySet<String>())
        private set

    /** Songs that did not arrive because the connection was lost. A song that the server refuses is not one of them. */
    private var cutOff by mutableStateOf(emptySet<String>())
    /** Songs that have arrived since there was last nothing to do. */
    private var arrived by mutableIntStateOf(0)

    /** What is on its way or waits for its turn. */
    data class Work(val arrived: Int, val total: Int, val progress: Float)

    /** Null when there is nothing left that could arrive now. */
    val work: Work?
        get() = progress.size.takeIf { it > 0 }?.let { left ->
            val total = arrived + left
            Work(arrived, total, ((arrived + progress.values.sum()) / total).coerceIn(0f, 1f))
        }

    /** Some songs can still arrive when the server is back. */
    val isCutOff: Boolean get() = cutOff.isNotEmpty()
    /** Bytes are coming in right now. */
    val isMoving: Boolean get() = running.isNotEmpty()

    /** Where the server has a song. Null while nothing should be downloaded. */
    var source: (Song) -> Source? = { null }
    var onConversionRefused: () -> Unit = {}
    var pinCover: (String) -> Unit = {}
    var unpinCover: (String) -> Unit = {}

    /** The index as lists. Sorting them takes a while and the screens ask often. */
    class Lists(index: DownloadIndex) {
        val albums: List<Album> = index.albums
        val artists: List<Artist> = index.artists
        val songs: List<Song> = index.allSongs
        val songIds: Set<String> = index.songs.keys
        val albumIds: Set<String> = albums.map { it.id }.toSet()
        val artistIds: Set<String> = artists.map { it.id }.toSet()
    }

    val lists: Lists by derivedStateOf { Lists(index) }

    /** Everything that is not finished, in the order it was asked for. */
    private val jobs = LinkedHashMap<String, Song>()
    private val running = mutableMapOf<String, Job>()

    suspend fun load() {
        // A file that was not finished starts again from the beginning.
        withContext(io) { files.listOrNull(folder).orEmpty().filter { it.name.endsWith(".part") }.forEach { files.discard(it) } }
        index = store.read(INDEX, DownloadIndex.serializer()) ?: DownloadIndex()
        for (song in store.read(JOBS, ListSerializer(Song.serializer())).orEmpty()) if (song.id !in index) {
            jobs[song.id] = song
            failed = failed + song.id
            cutOff = cutOff + song.id
        }
    }

    // State

    fun state(songId: String): DownloadState {
        if (songId in index) return DownloadState.Done
        progress[songId]?.let { return if (it > 0) DownloadState.Loading(it) else DownloadState.Waiting }
        return if (songId in failed) DownloadState.Failed else DownloadState.None
    }

    fun file(song: Song): Path? = index.songs[song.id]?.let { folder / it.fileName }?.takeIf(files::exists)

    fun isDownloaded(album: Album): Boolean {
        val pinned = index.pinnedAlbums[album.id] ?: return false
        val stored = index.albumSongs(album.id)
        return stored.isNotEmpty() && stored.size >= (pinned.songCount ?: album.songCount ?: 1) && jobs.values.none { it.albumId == album.id }
    }

    fun isDownloaded(playlist: Playlist): Boolean = index.isPlaylistComplete(playlist.id)

    fun isComplete(songs: List<Song>): Boolean = songs.isNotEmpty() && songs.all { it.id in index }

    /** How much of these songs is there, while some of them are on their way. */
    fun progress(songs: List<Song>): Float? {
        if (songs.none { it.id in progress }) return null
        return songs.sumOf { (if (it.id in index) 1f else progress[it.id] ?: 0f).toDouble() }.toFloat() / songs.size
    }

    fun isUnknown(song: Song): Boolean = song.id !in index && song.id !in jobs

    // Commands

    fun download(songs: List<Song>) {
        for (song in songs) {
            if (song.id in index || song.id in running) continue
            jobs[song.id] = song
            progress[song.id] = 0f
        }
        val ids = songs.map { it.id }.toSet()
        failed = failed - ids
        cutOff = cutOff - ids
        saveJobs()
        startNext()
    }

    fun download(album: AlbumDetail) {
        change(index.pinning(album.album))
        album.album.coverArt?.let(pinCover)
        download(album.songs)
    }

    fun download(playlist: PlaylistDetail) {
        change(index.pinning(playlist.playlist, playlist.songs.map { it.id }))
        download(playlist.songs)
    }

    fun remove(songIds: Collection<String>) {
        if (songIds.isEmpty()) return
        var updated = index
        val gone = mutableListOf<DownloadedSong>()
        for (id in songIds) {
            forget(id)
            updated.songs[id]?.let(gone::add)
            updated = updated.removing(id)
        }
        change(updated)
        val covers = updated.songs.values.mapNotNull { it.song.coverArt }.toSet() + updated.pinnedAlbums.values.mapNotNull { it.coverArt }
        gone.mapNotNull { it.song.coverArt }.distinct().filter { it !in covers }.forEach(unpinCover)
        scope.launch(io) { for (entry in gone) files.discard(folder / entry.fileName) }
        saveJobs()
        startNext()
    }

    fun remove(album: Album) {
        change(index.unpinningAlbum(album.id))
        remove(index.albumSongs(album.id).map { it.id } + jobs.values.filter { it.albumId == album.id }.map { it.id })
    }

    fun remove(playlist: Playlist) {
        val songs = index.playlistSongs[playlist.id].orEmpty()
        change(index.unpinningPlaylist(playlist.id))
        remove(songs)
    }

    fun removeAll() {
        val covers = lists.albums.mapNotNull { it.coverArt }
        jobs.keys.toList().forEach(::forget)
        failed = emptySet()
        change(DownloadIndex())
        covers.forEach(unpinCover)
        scope.launch(io) { files.discard(folder) }
        saveJobs()
    }

    /** What has not arrived is not wanted any more. What is on the device stays. */
    fun cancelUnfinished() {
        val songs = jobs.values.toList()
        if (songs.isEmpty()) return
        // An album or a playlist that was asked for as a whole would bring them back.
        var updated = index
        for (album in songs.mapNotNull { it.albumId }.distinct()) updated = updated.unpinningAlbum(album)
        for ((playlist, ids) in updated.playlistSongs) if (ids.any { it in jobs }) updated = updated.unpinningPlaylist(playlist)
        val covers = updated.songs.values.mapNotNull { it.song.coverArt }.toSet() + updated.pinnedAlbums.values.mapNotNull { it.coverArt }
        songs.forEach { forget(it.id) }
        change(updated)
        songs.mapNotNull { it.coverArt }.distinct().filter { it !in covers }.forEach(unpinCover)
        saveJobs()
    }

    private fun forget(songId: String) {
        running.remove(songId)?.cancel()
        progress.remove(songId)
        jobs.remove(songId)
        if (songId in failed) failed = failed - songId
        if (songId in cutOff) cutOff = cutOff - songId
        if (progress.isEmpty()) arrived = 0
    }

    /** Tries again what did not arrive, for example when the server is back. */
    fun retryFailed() {
        if (failed.isNotEmpty()) download(jobs.values.filter { it.id in failed }) else startNext()
    }

    /** The address or the password is another one. */
    fun restart() {
        running.values.forEach { it.cancel() }
        running.clear()
        download(jobs.values.toList())
    }

    /** The server may know more about a song now, such as how loud it is. */
    fun adoptTags(songs: List<Song>) {
        val changed = songs.filter { song -> index.songs[song.id]?.let { it.song != song } ?: false }
        if (changed.isEmpty()) return
        change(index.copy(songs = index.songs + changed.associate { it.id to index.songs.getValue(it.id).copy(song = it) }))
    }

    // Work

    /** The rules may be different now: the network, the offline mode, or the setting for the mobile connection. */
    fun startNext() {
        for (song in jobs.values.toList()) {
            if (running.size >= AT_ONCE) return
            if (song.id in running || song.id in failed) continue
            val source = source(song) ?: return
            running[song.id] = scope.launch { fetch(song, source) }
        }
    }

    /** What is running stops and waits, because the connection is not one for downloads any more. */
    fun hold() {
        running.values.forEach { it.cancel() }
        running.keys.forEach { progress[it] = 0f }
        running.clear()
    }

    private suspend fun fetch(song: Song, source: Source) {
        val name = "${safeFileName(song.id)}.${source.extension}"
        try {
            val bytes = withContext(io) {
                files.createDirectories(folder)
                val part = folder / "$name.part"
                val bytes = fetcher.fetch(source.url, part) { value -> scope.launch { show(song.id, value) } }
                files.atomicMove(part, folder / name)
                bytes
            }
            running.remove(song.id)
            jobs.remove(song.id)
            progress.remove(song.id)
            arrived = if (progress.isEmpty()) 0 else arrived + 1
            change(index.adding(DownloadedSong(song, name, bytes, Clock.System.now())))
            song.coverArt?.let(pinCover)
            saveJobs()
        } catch (error: CancellationException) {
            throw error
        } catch (error: RefusedFileException) {
            running.remove(song.id)
            if (source.isConverted) {
                onConversionRefused()
                if (source(song)?.isConverted == false) return startNext()
            }
            fail(song, isCutOff = error.status in BUSY)
        } catch (_: IOException) {
            running.remove(song.id)
            fail(song, isCutOff = true)
        }
        startNext()
    }

    private fun show(songId: String, value: Float) {
        val shown = progress[songId] ?: return
        if (songId in running && (abs(shown - value) >= 0.02f || value >= 1)) progress[songId] = value.coerceAtLeast(0.01f)
    }

    private fun fail(song: Song, isCutOff: Boolean) {
        progress.remove(song.id)
        failed = failed + song.id
        if (isCutOff) cutOff = cutOff + song.id
        if (progress.isEmpty()) arrived = 0
    }

    private fun change(index: DownloadIndex) {
        this.index = index
        scope.launch { store.write(INDEX, DownloadIndex.serializer(), index) }
    }

    private fun saveJobs() {
        val songs = jobs.values.toList()
        scope.launch { store.write(JOBS, ListSerializer(Song.serializer()), songs) }
    }

    private companion object {
        const val AT_ONCE = 3
        /** The server has too much to do, which passes. */
        val BUSY = setOf(429, 502, 503, 504)
        const val INDEX = "downloads"
        const val JOBS = "downloads.unfinished"
    }
}
