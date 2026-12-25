package app.backwater.app

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.backwater.core.Album
import app.backwater.core.AlbumDetail
import app.backwater.core.AlbumListKind
import app.backwater.core.AlbumSortKey
import app.backwater.core.Artist
import app.backwater.core.ArtistDetail
import app.backwater.core.ArtistInfo
import app.backwater.core.LibrarySort
import app.backwater.core.ListenBrainz
import app.backwater.core.ListenCounts
import app.backwater.core.Lyrics
import app.backwater.core.PendingAction
import app.backwater.core.PendingActions
import app.backwater.core.Playlist
import app.backwater.core.PlaylistDetail
import app.backwater.core.PopularSongs
import app.backwater.core.SearchResults
import app.backwater.core.Song
import app.backwater.core.SortChoice
import app.backwater.core.SubsonicClient
import app.backwater.core.SubsonicError
import app.backwater.core.hasPlayHistory
import kotlin.time.Clock
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer

/** Something to tell the user in passing. The text itself is chosen where it is shown. */
data class Message(val kind: Kind, val detail: String = "") {
    enum class Kind { PlaysNext, PlaysLast, NothingToPlay, PlaylistsNeedServer, AddedToPlaylist, NothingFound, FromServer }
}

private val SubsonicError.isConnection: Boolean get() = this is SubsonicError.Unreachable || this is SubsonicError.Http || this is SubsonicError.NotSubsonic

/** The songs of an album to mark with a star, or why there are none. */
sealed interface AlbumStars {
    data class Songs(val ids: Set<String>) : AlbumStars
    data class Missing(val reason: Reason) : AlbumStars

    enum class Reason { Unrecognized, TooFewPlays, Offline, Unanswered }
}

/** What the server has. A stored copy is shown first, then the answer of the server. */
class Library(private val platform: Platform, private val scope: CoroutineScope, private val listenBrainz: ListenBrainz? = null) {
    private val cache = Store(platform.files, platform.cacheFolder / "library", platform.io)
    /** What stays on the device with the downloads. */
    private val kept = Store(platform.files, platform.dataFolder / "kept", platform.io)
    private val store = Store(platform.files, platform.dataFolder / "state", platform.io)

    var artists by mutableStateOf(emptyList<Artist>())
        internal set
    var albums by mutableStateOf(emptyList<Album>())
        internal set
    var recentlyPlayed by mutableStateOf(emptyList<Album>())
        internal set
    var mostPlayed by mutableStateOf(emptyList<Album>())
        internal set
    var playlists by mutableStateOf(emptyList<Playlist>())
        internal set
    /** The songs with a heart, the newest heart first. */
    var starred by mutableStateOf(emptyList<Song>())
        private set
    var hasLoaded by mutableStateOf(false)
        internal set
    var message by mutableStateOf<Message?>(null)

    val starredIds: Set<String> by derivedStateOf { starred.map { it.id }.toSet() }
    /** False when the server keeps no record of what was played, so nothing can be built on it. */
    val hasPlayHistory: Boolean by derivedStateOf { recentlyPlayed.hasPlayHistory || albums.hasPlayHistory }

    /** The picture of an artist, or a cover of one of their albums when the server has no picture. */
    private val artistCovers: Map<String, String> by derivedStateOf {
        buildMap {
            for (album in albums.sortedBy { it.year ?: 0 }) {
                val cover = album.coverArt?.takeIf { it.isNotEmpty() } ?: continue
                for (artist in album.artists) put(artist.id, cover)
                album.artistId?.let { put(it, cover) }
            }
        }
    }

    fun cover(artist: Artist): String? = artist.coverArt?.takeIf { it.isNotEmpty() } ?: artistCovers[artist.id]

    var client: SubsonicClient? = null
    var isOffline: () -> Boolean = { false }
    var offlinePlaylist: (String) -> PlaylistDetail? = { null }
    var onStarsChanged: () -> Unit = {}
    var onSongsLoaded: (List<Song>) -> Unit = {}
    /** The words of a song came back with other times, so a correction made for the old ones no longer fits. */
    var onNewTimings: (Song) -> Unit = {}

    private val seeded = mutableMapOf<String, Any>()
    /** Changes when everything that is kept goes away, so that nothing is written after that. */
    private var keptGeneration = 0
    private val shown = mutableSetOf<String>()
    private var pending = PendingActions()
    private var starChanges = 0
    private var starsInFlight = 0
    /** True once the list of the server is the one shown. An empty or stored list must not remove downloads. */
    var hasServerStars = false
        internal set

    fun reset() {
        artists = emptyList()
        albums = emptyList()
        recentlyPlayed = emptyList()
        mostPlayed = emptyList()
        playlists = emptyList()
        starred = emptyList()
        hasLoaded = false
        shown.clear()
        seeded.clear()
    }

    // Loading

    /** Shows the stored copy the first time, then the one of the server. Returns whether the server answered. */
    private suspend fun <Value> load(
        key: String, serializer: KSerializer<Value>, isQuiet: Boolean,
        isCurrent: (isFresh: Boolean) -> Boolean = { true }, apply: (Value) -> Unit, fetch: suspend (SubsonicClient) -> Value,
    ): Boolean {
        if (key !in shown) cache.read(key, serializer)?.let { if (shown.add(key) && isCurrent(false)) apply(it) }
        val client = client
        if (client == null || isOffline()) return false
        try {
            val fresh = withContext(platform.io) { fetch(client) }
            if (client !== this.client) return false
            if (!isCurrent(true)) return true
            shown += key
            apply(fresh)
            cache.write(key, serializer, fresh)
            return true
        } catch (error: SubsonicError) {
            if (!error.isConnection && !isQuiet) tell(error)
        }
        return false
    }

    private fun tell(error: SubsonicError) {
        message = Message(Message.Kind.FromServer, error.message.orEmpty())
    }

    suspend fun refresh(isQuiet: Boolean): Boolean = coroutineScope {
        val albumList = ListSerializer(Album.serializer())
        val results = listOf(
            async { load("home.recent", albumList, isQuiet, apply = { recentlyPlayed = it }) { sendPending(); it.albums(AlbumListKind.Recent, 18) } },
            async { load("home.frequent", albumList, isQuiet, apply = { mostPlayed = it }) { it.albums(AlbumListKind.Frequent, 18) } },
            async { refreshStarred(isQuiet) },
            async { refreshPlaylists(isQuiet) },
            async { load("artists", ListSerializer(Artist.serializer()), isQuiet, apply = { artists = it }) { it.artists() } },
            async { load("albums", albumList, isQuiet, apply = { albums = it }) { it.allAlbums() } },
        ).awaitAll()
        hasLoaded = true
        results.all { it }
    }

    suspend fun refreshPlaylists(isQuiet: Boolean = true): Boolean =
        load("playlists", ListSerializer(Playlist.serializer()), isQuiet, apply = { playlists = it }) { it.playlists() }

    private suspend fun refreshStarred(isQuiet: Boolean): Boolean {
        while (true) {
            val changes = starChanges
            var isDiscarded = false
            val succeeded = load("starred", ListSerializer(Song.serializer()), isQuiet, isCurrent = { isFresh ->
                // A heart touched while the server was answering is newer than the answer.
                val isCurrent = starChanges == changes && starsInFlight == 0
                if (isFresh) {
                    hasServerStars = isCurrent
                    isDiscarded = !isCurrent
                }
                isCurrent
            }, apply = ::showStarred) {
                sendPending()
                // Without a heart that is still waiting here, the list of the server would be out of date.
                if (pending.items.any { action -> action.starred != null }) throw SubsonicError.Unreachable("")
                it.starredSongs()
            }
            if (!isDiscarded || starsInFlight > 0) return succeeded
        }
    }

    internal fun showStarred(songs: List<Song>) {
        starred = songs.sortedByDescending { it.starred ?: Instant.DISTANT_PAST }
    }

    internal fun seed(key: String, value: Any) {
        seeded[key] = value
    }

    // Details

    /** The answer of the server, or the stored copy when it is out of reach. */
    private suspend fun <Value : Any> detail(key: String, serializer: KSerializer<Value>, fetch: suspend (SubsonicClient) -> Value): Value {
        val client = client
        if (client != null && !isOffline()) {
            try {
                return withContext(platform.io) { fetch(client) }.also { cache.write(key, serializer, it) }
            } catch (error: SubsonicError) {
                if (!error.isConnection) throw error
            }
        }
        @Suppress("UNCHECKED_CAST")
        return seeded[key] as Value? ?: cache.read(key, serializer) ?: throw SubsonicError.Unreachable("")
    }

    /** What is known already, so a screen does not start empty. */
    suspend fun storedAlbum(id: String): AlbumDetail? = seeded["album.$id"] as AlbumDetail? ?: cache.read("album.$id", AlbumDetail.serializer())

    suspend fun storedPlaylist(id: String): PlaylistDetail? = seeded["playlist.$id"] as PlaylistDetail? ?: cache.read("playlist.$id", PlaylistDetail.serializer())

    suspend fun storedArtist(id: String): ArtistDetail? = seeded["artist.$id"] as ArtistDetail? ?: cache.read("artist.$id", ArtistDetail.serializer())

    suspend fun album(id: String): AlbumDetail = detail("album.$id", AlbumDetail.serializer()) { it.album(id) }.also { onSongsLoaded(it.songs) }

    suspend fun artist(id: String): ArtistDetail = detail("artist.$id", ArtistDetail.serializer()) { it.artist(id) }

    suspend fun artistInfo(id: String): ArtistInfo? = try {
        detail("artistInfo.$id", ArtistInfo.serializer()) { it.artistInfo(id) }
    } catch (_: SubsonicError) {
        null
    }

    suspend fun playlist(id: String): PlaylistDetail = try {
        detail("playlist.$id", PlaylistDetail.serializer()) { it.playlist(id) }.also { onSongsLoaded(it.songs) }
    } catch (error: SubsonicError) {
        offlinePlaylist(id) ?: throw error
    }

    /** The words that are kept here at once, and then those of the server when they are different. */
    fun lyrics(song: Song): Flow<Lyrics?> = flow {
        val stored = storedLyrics(song)
        if (stored != null) emit(stored)
        val current = try {
            currentLyrics(song)
        } catch (_: SubsonicError) {
            stored
        }
        if (stored == null || current != stored) emit(current)
    }

    suspend fun storedLyrics(song: Song): Lyrics? {
        val key = "lyrics.${song.id}"
        return seeded[key] as Lyrics? ?: cache.read(key, Lyrics.serializer()) ?: kept.read(key, Lyrics.serializer())
    }

    /** Asks the server, because the files there can get better words later. The copies here follow. Throws when there is no answer. */
    private suspend fun currentLyrics(song: Song): Lyrics? {
        val client = client?.takeIf { !isOffline() } ?: throw SubsonicError.Unreachable("")
        val key = "lyrics.${song.id}"
        val generation = keptGeneration
        val stored = storedLyrics(song)
        val current = withContext(platform.io) { client.lyrics(song.id) }
        // Someone has signed out in the meantime. Another address of the same server is fine.
        if (client.credentials != this.client?.credentials) throw SubsonicError.Unreachable("")
        if (stored != null && stored.isSynced && stored.lines.map { it.start } != current?.lines?.map { it.start }) onNewTimings(song)
        if (current != null) {
            if (stored != current) cache.write(key, Lyrics.serializer(), current)
            val copy = kept.read(key, Lyrics.serializer())
            if (copy != null && copy != current && generation == keptGeneration) kept.write(key, Lyrics.serializer(), current)
        } else if (stored != null) {
            cache.remove(key)
            kept.remove(key)
        }
        return current
    }

    /** Keeps the words of downloaded songs with them. */
    suspend fun keepLyrics(songs: List<Song>) {
        val generation = keptGeneration
        for (song in songs) {
            val words = try {
                currentLyrics(song)
            } catch (_: SubsonicError) {
                storedLyrics(song)
            }
            if (generation != keptGeneration) return
            if (words != null) kept.write("lyrics.${song.id}", Lyrics.serializer(), words)
        }
    }

    // Popular songs

    /**
     * The songs of an album that people play most, from the counts kept here or from ListenBrainz.
     * Counts that give no star are asked for again every time, and all of them when it is [recalculating].
     */
    suspend fun popularSongs(songs: List<Song>, album: Album, recalculating: Boolean = false): AlbumStars {
        val comparison = PopularSongs.comparison(songs, album) ?: return AlbumStars.Missing(AlbumStars.Reason.Unrecognized)
        fun stars(counts: ListenCounts) = PopularSongs.pick(songs, comparison, counts.listens)
        val counts = listens(comparison, album.id) { recalculating || stars(it).isEmpty() }
            ?: return AlbumStars.Missing(if (isOffline()) AlbumStars.Reason.Offline else AlbumStars.Reason.Unanswered)
        val found = stars(counts)
        if (found.isNotEmpty()) return AlbumStars.Songs(found)
        return AlbumStars.Missing(if (counts.isRecognized) AlbumStars.Reason.TooFewPlays else AlbumStars.Reason.Unrecognized)
    }

    /**
     * Keeps the counts of a downloaded album with it. An album that cannot be compared is noted too, so it is not
     * looked up again. False when ListenBrainz did not answer.
     */
    suspend fun keepListens(songs: List<Song>, album: Album): Boolean {
        val generation = keptGeneration
        val comparison = PopularSongs.comparison(songs, album)
        val counts = if (comparison == null) ListenCounts.nothing() else listens(comparison, album.id) ?: return false
        if (generation == keptGeneration) kept.write("listens.${album.id}", ListenCounts.serializer(), counts)
        return true
    }

    suspend fun hasKeptListens(albumId: String): Boolean = kept.read("listens.$albumId", ListenCounts.serializer())?.listens?.isNotEmpty() ?: false

    /** The counts kept here while they are fresh. Those that are [rejected] are no answer, so without a new one there is none. */
    private suspend fun listens(comparison: PopularSongs.Comparison, albumId: String, rejected: (ListenCounts) -> Boolean = { false }): ListenCounts? {
        val key = "listens.$albumId"
        val keys = comparison.keys
        val stored = (seeded[key] as ListenCounts? ?: cache.read(key, ListenCounts.serializer()))?.takeIf { it.covers(keys) }
            ?: kept.read(key, ListenCounts.serializer())?.takeIf { it.covers(keys) }
        if (isOffline()) return stored
        val isRejected = stored != null && rejected(stored)
        if (stored != null && stored.isFresh() && !isRejected) return stored
        val generation = keptGeneration
        val service = listenBrainz ?: return stored
        val listens = service.listens(comparison) ?: return stored.takeIf { !isRejected }
        val fresh = ListenCounts.now(listens)
        cache.write(key, ListenCounts.serializer(), fresh)
        if (generation == keptGeneration && kept.read(key, ListenCounts.serializer()) != null) kept.write(key, ListenCounts.serializer(), fresh)
        return fresh
    }

    suspend fun songs(artist: Artist): List<Song> {
        val albums = LibrarySort.albums(artist(artist.id).albums, SortChoice(AlbumSortKey.Year, true))
        // A few at a time, because someone may be waiting for a long discography.
        return albums.chunked(4).flatMap { part -> coroutineScope { part.map { async { songs(it) } }.awaitAll() } }.flatten()
    }

    suspend fun songs(album: Album): List<Song> = try {
        album(album.id).songs
    } catch (_: SubsonicError) {
        emptyList()
    }

    suspend fun search(text: String): SearchResults {
        val client = client?.takeIf { !isOffline() } ?: return SearchResults()
        return try {
            withContext(platform.io) { client.search(text) }
        } catch (_: SubsonicError) {
            SearchResults()
        }
    }

    suspend fun songsOfGenre(genre: String): List<Song> {
        val client = client?.takeIf { !isOffline() } ?: return emptyList()
        return try {
            withContext(platform.io) { client.songsOfGenre(genre) }
        } catch (_: SubsonicError) {
            emptyList()
        }
    }

    // Hearts and plays

    fun toggleStar(song: Song) {
        val hasHeart = song.id !in starredIds
        val others = starred.filterNot { it.id == song.id }
        setStarred(if (hasHeart) listOf(song.copy(starred = Clock.System.now())) + others else others, listOf(song.id), hasHeart)
    }

    /** Gives a heart to the songs that have none, in their order. */
    fun star(songs: List<Song>) {
        val missing = songs.filter { it.id !in starredIds }.distinctBy { it.id }
        if (missing.isEmpty()) return
        val now = Clock.System.now()
        // The server dates each heart when it arrives, so the first song goes last.
        setStarred(missing.mapIndexed { index, song -> song.copy(starred = now - index.milliseconds) } + starred, missing.reversed().map { it.id }, true)
    }

    private fun setStarred(songs: List<Song>, changed: List<String>, value: Boolean) {
        starred = songs
        starChanges++
        starsInFlight++
        scope.launch {
            cache.write("starred", ListSerializer(Song.serializer()), songs)
            for (id in changed) send(PendingAction(id, starred = value))
            starsInFlight--
            starChanges++
        }
        onStarsChanged()
    }

    fun report(song: Song, isSubmission: Boolean) {
        val time = Clock.System.now().toEpochMilliseconds()
        scope.launch {
            if (isSubmission) {
                send(PendingAction(song.id, playedAt = time))
            } else {
                val client = client?.takeIf { !isOffline() } ?: return@launch
                try {
                    withContext(platform.io) { client.scrobble(song.id, submission = false, atMilliseconds = time) }
                } catch (_: SubsonicError) {
                    // Only tells others what plays right now.
                }
            }
        }
    }

    private suspend fun send(action: PendingAction) {
        val client = client?.takeIf { !isOffline() }
        try {
            if (client == null) keepForLater(action) else withContext(platform.io) { perform(action, client) }
        } catch (error: SubsonicError) {
            if (error.isConnection) keepForLater(action) else if (action.starred != null) tell(error)
        }
    }

    private suspend fun perform(action: PendingAction, client: SubsonicClient) {
        action.starred?.let { client.setStarred(it, action.songId) }
        action.playedAt?.let { client.scrobble(action.songId, submission = true, atMilliseconds = it) }
    }

    private suspend fun keepForLater(action: PendingAction) {
        pending = pending.adding(action)
        savePending()
    }

    private suspend fun savePending() = store.write(PENDING, PendingActions.serializer(), pending)

    suspend fun loadPending() {
        pending = store.read(PENDING, PendingActions.serializer()) ?: PendingActions()
    }

    private var sending: Job? = null

    /** Sends what was done offline. Whoever needs an up to date answer waits for this first. */
    private suspend fun sendPending() = withContext(scope.coroutineContext) {
        sending?.join()
        if (pending.items.isEmpty()) return@withContext
        val job = scope.launch {
            while (pending.items.isNotEmpty()) {
                val client = client?.takeIf { !isOffline() } ?: break
                val action = pending.items.first()
                try {
                    withContext(platform.io) { perform(action, client) }
                } catch (error: SubsonicError) {
                    if (error.isConnection) break
                    // The server knows neither the song nor the heart any more.
                }
                pending = PendingActions(pending.items - action)
            }
            savePending()
        }
        sending = job
        job.join()
    }

    // Playlists

    suspend fun createPlaylist(name: String, songs: List<Song> = emptyList()): Boolean = change { it.createPlaylist(name, songs.map(Song::id)) }

    suspend fun add(songs: List<Song>, playlist: Playlist): Boolean {
        if (playlist.id != Favorites.ID) return change { it.updatePlaylist(playlist.id, adding = songs.map(Song::id)) }
        star(songs)
        return true
    }

    suspend fun rename(playlist: Playlist, name: String): Boolean = change { it.updatePlaylist(playlist.id, name = name) }

    suspend fun removeSongs(indexes: List<Int>, playlist: Playlist): Boolean = change { it.updatePlaylist(playlist.id, removingIndexes = indexes) }

    suspend fun reorder(playlist: Playlist, songs: List<Song>): Boolean = change { it.replacePlaylistSongs(playlist.id, songs.map(Song::id)) }

    suspend fun delete(playlist: Playlist): Boolean = change { it.deletePlaylist(playlist.id) }

    private suspend fun change(action: suspend (SubsonicClient) -> Unit): Boolean {
        val client = client?.takeIf { !isOffline() }
        if (client == null) {
            message = Message(Message.Kind.PlaylistsNeedServer)
            return false
        }
        return try {
            withContext(platform.io) { action(client) }
            refreshPlaylists()
            true
        } catch (error: SubsonicError) {
            if (error.isConnection) message = Message(Message.Kind.PlaylistsNeedServer) else tell(error)
            false
        }
    }

    // Storage

    suspend fun size(): Long = cache.size()

    suspend fun clearCache() = cache.clear()

    suspend fun removeKept() {
        keptGeneration++
        kept.clear()
    }

    suspend fun forget() {
        keptGeneration++
        sending?.cancel()
        pending = PendingActions()
        store.remove(PENDING)
        cache.clear()
        kept.clear()
        reset()
    }

    private companion object {
        const val PENDING = "pending"
    }
}
