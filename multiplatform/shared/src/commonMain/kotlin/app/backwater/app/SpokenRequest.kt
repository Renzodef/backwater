package app.backwater.app

import app.backwater.core.Album
import app.backwater.core.Playlist
import app.backwater.core.SearchHit
import app.backwater.core.SearchIndex
import app.backwater.core.SearchQuery
import app.backwater.core.SearchResults
import app.backwater.core.Song
import app.backwater.resources.*
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Instant
import kotlinx.coroutines.delay
import org.jetbrains.compose.resources.getString

/** What someone asked a voice assistant to play. */
data class SpokenRequest(
    val kind: Kind = Kind.Any, val name: String? = null, val artist: String? = null, val album: String? = null, val genre: String? = null,
) {
    enum class Kind { Any, Artist, Album, Playlist, Song, Genre }
}

/** Something that can be played. */
sealed interface SpokenMatch {
    data class Hit(val hit: SearchHit) : SpokenMatch
    data class OfGenre(val name: String) : SpokenMatch
    /** No name was given: the music that was playing last, or the favorites. */
    data object Anything : SpokenMatch
}

/** Waits until the app knows its library. It may have been opened for this request only. False when nobody is signed in. */
suspend fun AppModel.isReadyForRequest(): Boolean {
    repeat(100) { if (phase == Phase.Launching) delay(50.milliseconds) }
    // The names come from the last sync, which is read from the device.
    repeat(40) { if (phase == Phase.Ready && visibleArtists.isEmpty() && !isOffline) delay(50.milliseconds) }
    return phase == Phase.Ready
}

suspend fun AppModel.find(request: SpokenRequest): SpokenMatch? {
    val artist = request.artist.trimmed
    val album = request.album.trimmed
    val genre = request.genre.trimmed
    val given = request.name.trimmed
    val name = given ?: album ?: artist ?: return if (genre == null) SpokenMatch.Anything else findGenre(genre, isExact = false)
    val kind = if (given != null) request.kind else if (album != null) SpokenRequest.Kind.Album else SpokenRequest.Kind.Artist
    fun isWanted(hit: SearchHit) = hit.fits(kind) && (artist == null || hit.isBy(artist))
    val index = SearchIndex(visibleArtists, visibleAlbums, namedPlaylists(), if (isOffline) downloads.lists.songs else library.starred)
    for (text in SearchQuery.candidates(name)) {
        val answer = if (kind == SpokenRequest.Kind.Artist || kind == SpokenRequest.Kind.Playlist) SearchResults() else library.search(listOfNotNull(text, artist).joinToString(" "))
        index.hits(text, answer, trustsExtra = false).firstOrNull(::isWanted)?.let { return SpokenMatch.Hit(it) }
    }
    // A name that was heard a little wrong is still better than no music.
    index.closest(name, ::isWanted)?.let { return SpokenMatch.Hit(it) }
    return when (kind) {
        SpokenRequest.Kind.Any, SpokenRequest.Kind.Genre -> findGenre(name, isExact = true)
        SpokenRequest.Kind.Album, SpokenRequest.Kind.Song -> find(SpokenRequest(name = name))
        SpokenRequest.Kind.Artist, SpokenRequest.Kind.Playlist -> null
    }
}

/** Speech gives "jazz", and the library may only have "Jazz Fusion". */
private fun AppModel.findGenre(name: String, isExact: Boolean): SpokenMatch? {
    val genres = visibleAlbums.mapNotNull { it.genre }
    val wanted = SearchIndex.fold(name)
    return (genres.firstOrNull { SearchIndex.fold(it) == wanted } ?: genres.firstOrNull { !isExact && wanted in SearchIndex.fold(it) })?.let(SpokenMatch::OfGenre)
}

/** The playlists with the name of the favorites in the language of the device. */
suspend fun AppModel.namedPlaylists(): List<Playlist> {
    val name = getString(Res.string.favorites)
    return visiblePlaylists.map { if (it.id == Favorites.ID) it.copy(name = name) else it }
}

/**
 * Makes this the queue, and starts it unless the play button comes later. A mix of an artist or a genre is more like
 * what people ask for than the first album. False when there is nothing to play.
 */
suspend fun AppModel.play(match: SpokenMatch, starts: Boolean = true): Boolean {
    var mixes = false
    val songs: List<Song> = when (match) {
        SpokenMatch.Anything -> {
            if (!player.queue.isEmpty) {
                if (starts) player.resume()
                return true
            }
            mixes = true
            library.starred.filter(::isPlayable).ifEmpty { visibleAlbums.maxByOrNull { it.created ?: Instant.DISTANT_PAST }?.let { songs(it) }.orEmpty() }
        }
        is SpokenMatch.OfGenre -> {
            mixes = true
            if (isOffline) downloads.lists.songs.filter { it.genre == match.name } else library.songsOfGenre(match.name)
        }
        is SpokenMatch.Hit -> when (val hit = match.hit) {
            is SearchHit.OfArtist -> {
                mixes = true
                songs(hit.artist)
            }
            is SearchHit.OfAlbum -> songs(hit.album)
            is SearchHit.OfPlaylist -> songs(hit.playlist)
            is SearchHit.OfSong -> listOf(hit.song)
        }
    }
    return put(songs, isShuffled = mixes, starts = starts)
}

/** Makes these songs the queue, as far as they can be played now. */
fun AppModel.put(songs: List<Song>, start: Int? = null, isShuffled: Boolean = false, starts: Boolean = true): Boolean {
    val list = songs.withIndex().filter { isPlayable(it.value) }
    if (list.isEmpty()) return false
    val place = when {
        // When the wanted song is not there, the one after it is the closest to what was asked.
        start != null -> list.indexOfFirst { it.index >= start }.coerceAtLeast(0)
        isShuffled -> list.indices.random()
        else -> 0
    }
    if (starts) player.play(list.map { it.value }, place, isShuffled) else player.prepare(list.map { it.value }, place, isShuffled)
    return true
}

private val String?.trimmed: String? get() = this?.trim()?.takeIf { it.isNotEmpty() }

private fun SearchHit.fits(kind: SpokenRequest.Kind): Boolean = when (kind) {
    SpokenRequest.Kind.Any -> true
    SpokenRequest.Kind.Artist -> this is SearchHit.OfArtist
    SpokenRequest.Kind.Album -> this is SearchHit.OfAlbum
    SpokenRequest.Kind.Playlist -> this is SearchHit.OfPlaylist
    SpokenRequest.Kind.Song -> this is SearchHit.OfSong
    SpokenRequest.Kind.Genre -> false
}
