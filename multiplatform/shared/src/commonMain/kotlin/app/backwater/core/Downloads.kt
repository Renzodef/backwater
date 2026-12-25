package app.backwater.core

import kotlin.time.Instant
import kotlinx.serialization.Serializable

@Serializable
data class DownloadedSong(val song: Song, val fileName: String, val bytes: Long, @Serializable(InstantSerializer::class) val addedAt: Instant? = null)

/** What is on the device, and why. */
@Serializable
data class DownloadIndex(
    val songs: Map<String, DownloadedSong> = emptyMap(),
    val pinnedAlbums: Map<String, Album> = emptyMap(),
    val pinnedPlaylists: Map<String, Playlist> = emptyMap(),
    val playlistSongs: Map<String, List<String>> = emptyMap(),
) {
    val totalBytes: Long get() = songs.values.sumOf { it.bytes }

    operator fun contains(songId: String): Boolean = songId in songs

    fun adding(entry: DownloadedSong) = copy(songs = songs + (entry.song.id to entry))

    fun removing(songId: String) = copy(songs = songs - songId)

    fun pinning(album: Album) = copy(pinnedAlbums = pinnedAlbums + (album.id to album))

    fun pinning(playlist: Playlist, songIds: List<String>) =
        copy(pinnedPlaylists = pinnedPlaylists + (playlist.id to playlist), playlistSongs = playlistSongs + (playlist.id to songIds))

    fun unpinningAlbum(id: String) = copy(pinnedAlbums = pinnedAlbums - id)

    fun unpinningPlaylist(id: String) = copy(pinnedPlaylists = pinnedPlaylists - id, playlistSongs = playlistSongs - id)

    fun playlistDetail(id: String): PlaylistDetail? {
        val playlist = pinnedPlaylists[id] ?: return null
        return PlaylistDetail(playlist, playlistSongs[id].orEmpty().mapNotNull { songs[it]?.song })
    }

    fun isPlaylistComplete(id: String): Boolean = playlistSongs[id]?.all { it in songs } ?: false

    /** True when a downloaded album or playlist still needs this song. */
    fun isKept(songId: String, albumId: String?): Boolean = albumId in pinnedAlbums || playlistSongs.values.any { songId in it }

    val allSongs: List<Song> get() = songs.values.sortedByDescending { it.addedAt }.map { it.song }

    fun albumSongs(albumId: String): List<Song> = songs.values.map { it.song }.filter { it.albumId == albumId }
        .sortedWith(compareBy({ it.discNumber ?: 1 }, { it.track ?: 0 }, { it.title }))

    val albums: List<Album>
        get() = LibrarySort.albums(
            songs.values.filter { it.song.albumId != null }.groupBy { it.song.albumId!! }.map { (id, entries) ->
                val first = entries.first().song
                val album = pinnedAlbums[id] ?: Album(
                    id, first.album.orEmpty(), artist = first.artist, artistId = first.artistId, coverArt = first.coverArt, year = first.year, genre = first.genre,
                )
                album.copy(songCount = entries.size, duration = entries.sumOf { it.song.duration ?: 0 }, created = entries.mapNotNull { it.addedAt }.maxOrNull())
            },
            SortChoice(AlbumSortKey.DateAdded, false),
        )

    val artists: List<Artist>
        get() = LibrarySort.artists(
            albums.filter { it.artistId != null }.groupBy { it.artistId!! }.map { (id, albums) ->
                Artist(id, albums.first().artist.orEmpty(), albumCount = albums.size, coverArt = albums.first().coverArt)
            },
            SortChoice(ArtistSortKey.Name, true),
        )
}

/**
 * Remembers which favorites were already handled, so a download that was removed by hand does not come back,
 * and which songs are on the device only because of a heart, so they can go when the heart goes.
 */
@Serializable
data class FavoriteDownloads(private val songs: Set<String> = emptySet(), private val owned: Map<String, String> = emptyMap()) {
    data class Plan(val next: FavoriteDownloads, val songs: List<Song>, val removedSongs: List<String>)

    /** Pass [removing] only with a list that came from the server. */
    fun plan(starred: List<Song>, index: DownloadIndex, removing: Boolean): Plan {
        val ids = starred.map { it.id }.toSet()
        val gone = if (removing) owned.filterKeys { it !in ids } else emptyMap()
        val known = if (removing) songs intersect ids else songs
        return Plan(
            FavoriteDownloads(known + ids, owned - gone.keys),
            starred.filter { it.id !in known && it.id !in index },
            gone.filter { (id, album) -> !index.isKept(id, album) }.keys.sorted(),
        )
    }

    /** For songs that nobody had asked for before the heart. */
    fun owning(songs: List<Song>) = copy(owned = owned + songs.associate { it.id to it.albumId.orEmpty() })

    /** The user asked for these downloads, so taking a heart away no longer removes them. */
    fun releasing(songs: List<Song>) = copy(owned = owned - songs.map { it.id }.toSet())

    /** For an address that may belong to another library: nothing on the device depends on a heart any more. */
    fun releasingAll() = copy(owned = emptyMap())

    /** After every download was removed by hand: the current favorites must not come back on their own. */
    fun removedAll(starred: List<Song>) = FavoriteDownloads(songs + starred.map { it.id }, emptyMap())

    /** Turning the setting on again brings back favorites that are not on the device. */
    fun forgettingMissing(index: DownloadIndex) = copy(songs = songs.filter { it in index }.toSet())
}
