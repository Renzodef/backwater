package app.backwater.ui

import app.backwater.app.AppModel
import app.backwater.app.isReadyForRequest
import app.backwater.app.namedPlaylists
import app.backwater.app.put
import app.backwater.core.Album
import app.backwater.core.Artist
import app.backwater.core.LibraryGroup
import app.backwater.core.LibraryGroups
import app.backwater.core.LibraryKind
import app.backwater.core.LibrarySort
import app.backwater.core.ArtistSortKey
import app.backwater.core.arrivals
import app.backwater.core.Playlist
import app.backwater.core.SearchHit
import app.backwater.core.SearchIndex
import app.backwater.core.SearchQuery
import app.backwater.core.Song
import app.backwater.core.SubsonicError
import app.backwater.resources.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.jetbrains.compose.resources.getString

/**
 * The library as folders inside folders, for a car and for other programs that show music. The lists have the order
 * that was chosen on the phone, and without a connection they show what is on the device.
 */
class LibraryFolders(private val model: AppModel) {
    enum class Kind { Section, Part, Album, Artist, Playlist, Song, Mix }

    data class Entry(
        val id: String, val kind: Kind, val title: String, val subtitle: String = "", val cover: String? = null,
        /** Entries in a row with the same heading belong together. */
        val heading: String? = null,
        /** The entries inside are recognized by their covers more than by their names. */
        val showsCovers: Boolean = false,
    ) {
        val isPlayable: Boolean get() = kind == Kind.Song || kind == Kind.Mix
    }

    /** Songs that a search has found. One of them may be asked for by its name only. */
    private val found = LinkedHashMap<String, Song>()

    /** What is inside. Null when there is no such folder any more. */
    suspend fun entries(id: String): List<Entry>? {
        if (!model.isReadyForRequest()) return null
        val path = split(id)
        return when (path.first()) {
            ROOT -> LibraryKind.entries.map { section(it) }
            ALBUMS -> part(path, albumParts()) { it.map { album -> entry(album) } }
            ARTISTS -> part(path, artistParts()) { it.map { artist -> entry(artist) } }
            PLAYLISTS -> model.namedPlaylists().map { entry(it) }
            ALBUM -> album(path)?.let { model.songs(it).filter(model::isPlayable) }?.let { songs -> withMix(id, songs.size) { songs.map { entry(id, it) } } }
            ARTIST -> albums(path)?.let { albums -> withMix(id, albums.size) { albums.map { entry(it, isByKnownArtist = true) } } }
            PLAYLIST -> playlist(path)?.let { model.songs(it).filter(model::isPlayable) }?.let { songs -> withMix(id, songs.size) { songs.map { entry(id, it).copy(cover = it.coverArt) } } }
            else -> null
        }
    }

    suspend fun entry(id: String): Entry? {
        if (!model.isReadyForRequest()) return null
        val path = split(id)
        return when (path.first()) {
            ROOT -> Entry(ROOT, Kind.Section, "Backwater")
            ALBUMS, ARTISTS, PLAYLISTS -> {
                val section = section(LibraryKind.entries.first { it.key == path.first() })
                path.getOrNull(1)?.let { section.copy(id = id, kind = Kind.Part, title = it) } ?: section
            }
            ALBUM -> album(path)?.let { album -> path.getOrNull(1)?.let { song -> model.songs(album).firstOrNull { it.id == path.getOrNull(2) }?.let { entry(join(ALBUM, path[1]), it) } } ?: entry(album) }
            ARTIST -> artist(path)?.let { entry(it) }
            PLAYLIST -> playlist(path)?.let { entry(it) }
            SONG -> song(path)?.let { foundEntry(it) }
            else -> null
        }
    }

    suspend fun search(text: String): List<Entry> {
        if (!model.isReadyForRequest()) return emptyList()
        val index = SearchIndex(model.visibleArtists, model.visibleAlbums, model.namedPlaylists(), if (model.isOffline) model.downloads.lists.songs else model.library.starred)
        for (query in SearchQuery.candidates(text)) {
            val hits = index.hits(query, model.library.search(query))
            if (hits.isEmpty()) continue
            val entries = hits.map { hit ->
                when (hit) {
                    is SearchHit.OfArtist -> entry(hit.artist).copy(heading = getString(Res.string.artists))
                    is SearchHit.OfAlbum -> entry(hit.album).copy(heading = getString(Res.string.albums))
                    is SearchHit.OfPlaylist -> entry(hit.playlist).copy(heading = getString(Res.string.playlists))
                    is SearchHit.OfSong -> foundEntry(hit.song).copy(heading = getString(Res.string.songs_title))
                }
            }
            return entries.groupBy { it.heading }.values.flatten()
        }
        return emptyList()
    }

    /** Makes this the queue: a song brings the album or the playlist it was found in. False when nothing can be played. */
    suspend fun play(id: String, starts: Boolean = true): Boolean {
        if (!model.isReadyForRequest()) return false
        val path = split(id)
        val isMix = path.first() == MIX
        val place = if (isMix) path.drop(1) else path
        val songs = when (place.firstOrNull()) {
            ALBUM -> album(place)?.let { model.songs(it) }
            ARTIST -> artist(place)?.let { model.songs(it) }
            PLAYLIST -> playlist(place)?.let { model.songs(it) }
            SONG -> song(place)?.let(::listOf)
            else -> null
        } ?: return false
        val start = place.getOrNull(2)?.takeIf { place.first() != SONG }?.let { song -> songs.indexOfFirst { it.id == song }.coerceAtLeast(0) }
        return model.put(songs, start, isShuffled = isMix || place.first() == ARTIST, starts = starts)
    }

    // Long lists

    private class Part<Item>(val title: String?, val items: List<Item>)

    private suspend fun albumParts(): List<Part<Album>> {
        val order = model.preferences.albumOrder
        val albums = model.visibleAlbums
        return parts(withContext(Dispatchers.Default) { LibraryGroups.albums(LibrarySort.albums(albums, order), order.key) })
    }

    private suspend fun artistParts(): List<Part<Artist>> {
        val order = model.preferences.artistOrder
        val artists = model.visibleArtists
        val albums = model.visibleAlbums
        return parts(withContext(Dispatchers.Default) {
            val arrivals = if (order.key == ArtistSortKey.DateAdded) albums.arrivals else emptyMap()
            LibraryGroups.artists(LibrarySort.artists(artists, order, arrivals), order.key, arrivals)
        })
    }

    private suspend fun <Item> parts(groups: List<LibraryGroup<Item>>): List<Part<Item>> = groups.flatMap { group ->
        val title = group.title?.name()
        val pieces = group.items.chunked(LIMIT)
        pieces.mapIndexed { index, items ->
            val from = index * LIMIT + 1
            Part(if (pieces.size == 1) title else listOfNotNull(title, "$from–${from + items.size - 1}").joinToString(" · "), items)
        }
    }

    /** A car takes only so many entries at once, so a long list becomes folders with the headings as names. */
    private suspend fun <Item> part(path: List<String>, parts: List<Part<Item>>, entries: suspend (List<Item>) -> List<Entry>): List<Entry>? {
        path.getOrNull(1)?.let { name -> return parts.filter { it.title.orEmpty() == name }.flatMap { it.items }.takeIf { it.isNotEmpty() }?.let { entries(it) } }
        val count = parts.sumOf { it.items.size }
        if (count <= LIMIT) {
            val hasHeadings = parts.size > 1 && count >= parts.size * 2
            return parts.flatMap { part -> entries(part.items).map { if (hasHeadings) it.copy(heading = part.title) else it } }
        }
        return parts.map { Entry(join(path.first(), it.title.orEmpty()), Kind.Part, it.title.orEmpty(), showsCovers = path.first() == ALBUMS) }.distinctBy { it.id }
    }

    // Entries

    private suspend fun section(kind: LibraryKind) = Entry(kind.key, Kind.Section, getString(kind.title), showsCovers = kind == LibraryKind.Albums)

    private fun entry(album: Album, isByKnownArtist: Boolean = false) = Entry(
        join(ALBUM, album.id), Kind.Album, album.name, (if (isByKnownArtist) album.year?.takeIf { it > 0 }?.toString() else album.artist).orEmpty(), album.coverArt,
    )

    private suspend fun entry(artist: Artist) = Entry(
        join(ARTIST, artist.id), Kind.Artist, artist.name, artist.albumCount?.let { counted(Res.plurals.albums, it) }.orEmpty(), model.library.cover(artist), showsCovers = true,
    )

    private suspend fun entry(playlist: Playlist) =
        Entry(join(PLAYLIST, playlist.id), Kind.Playlist, playlist.name, playlist.songCount?.let { counted(Res.plurals.songs, it) }.orEmpty(), playlist.coverArt)

    private fun entry(folder: String, song: Song) = Entry("$folder/${encode(song.id)}", Kind.Song, song.title, song.artist.orEmpty())

    private fun foundEntry(song: Song): Entry {
        found.remove(song.id)
        found[song.id] = song
        while (found.size > LIMIT) found.remove(found.keys.first())
        return Entry(join(SONG, song.albumId.orEmpty(), song.id), Kind.Song, song.title, song.artist.orEmpty(), song.coverArt)
    }

    private suspend fun withMix(folder: String, count: Int, entries: suspend () -> List<Entry>): List<Entry> =
        if (count > 1) listOf(Entry("$MIX/$folder", Kind.Mix, getString(Res.string.shuffle))) + entries() else entries()

    // What a name stands for

    private suspend fun album(path: List<String>): Album? {
        val id = path.getOrNull(1) ?: return null
        return model.visibleAlbums.firstOrNull { it.id == id } ?: try {
            model.library.album(id).album
        } catch (_: SubsonicError) {
            null
        }
    }

    private fun artist(path: List<String>): Artist? = path.getOrNull(1)?.let { id -> model.visibleArtists.firstOrNull { it.id == id } }

    private suspend fun albums(path: List<String>): List<Album>? {
        val id = path.getOrNull(1) ?: return null
        val albums = if (model.isOffline) model.downloads.lists.albums.filter { it.isBy(id) } else try {
            model.library.artist(id).albums
        } catch (_: SubsonicError) {
            return null
        }
        return newestFirst(albums)
    }

    private suspend fun playlist(path: List<String>): Playlist? = path.getOrNull(1)?.let { id -> model.namedPlaylists().firstOrNull { it.id == id } }

    private suspend fun song(path: List<String>): Song? {
        val id = path.getOrNull(2) ?: return null
        found[id]?.let { return it }
        return album(path)?.let { model.songs(it) }?.firstOrNull { it.id == id } ?: model.library.starred.firstOrNull { it.id == id }
    }

    companion object {
        const val ROOT = "root"
        /** More than this can be too much for the connection between a car and the app. */
        internal const val LIMIT = 300
        const val ALBUMS = "albums"
        const val ARTISTS = "artists"
        const val PLAYLISTS = "playlists"
        private const val ALBUM = "album"
        private const val ARTIST = "artist"
        private const val PLAYLIST = "playlist"
        private const val SONG = "song"
        private const val MIX = "mix"

        private val LibraryKind.key: String
            get() = when (this) {
                LibraryKind.Albums -> ALBUMS
                LibraryKind.Artists -> ARTISTS
                LibraryKind.Playlists -> PLAYLISTS
            }

        /** The folders that show the lists of the library, which change when the library does. */
        val sections: List<String> get() = LibraryKind.entries.map { it.key }

        private fun encode(name: String) = name.replace("%", "%25").replace("/", "%2F")

        private fun join(vararg path: String) = path.joinToString("/", transform = ::encode)

        private fun split(id: String) = id.split('/').map { it.replace("%2F", "/").replace("%25", "%") }
    }
}
