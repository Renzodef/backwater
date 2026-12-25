package app.backwater.core

import kotlin.time.Instant
import kotlinx.serialization.Serializable

enum class AlbumSortKey(val startsAscending: Boolean) {
    Title(true), Artist(true), Year(false), DateAdded(false), PlayCount(false), LastPlayed(false),
}

enum class ArtistSortKey(val startsAscending: Boolean) { Name(true), DateAdded(false), AlbumCount(false) }

enum class PlaylistSortKey(val startsAscending: Boolean) { Name(true), LastChanged(false), SongCount(false) }

/** How the songs of a playlist are shown. The first two are its own order, which the server keeps. */
enum class SongSortKey(val startsAscending: Boolean) {
    Playlist(true), DateAdded(false), Title(true), Artist(true), Album(true), Year(true),
}

@Serializable
data class SortChoice<Key>(val key: Key, val ascending: Boolean)

/** When the newest album of each artist arrived. The server gives no date for artists. */
val List<Album>.arrivals: Map<String, Instant>
    get() = buildMap {
        for (album in this@arrivals) {
            val created = album.created ?: continue
            for (id in (listOfNotNull(album.artistId) + album.artists.map { it.id }).toSet()) put(id, maxOf(created, get(id) ?: created))
        }
    }

/** Takes accents away and leaves everything else as it is. */
internal expect fun withoutAccents(text: String): String

object LibrarySort {
    private val leadingArticles = listOf("the ", "a ", "an ", "il ", "lo ", "la ", "i ", "gli ", "le ", "l'", "un ", "una ")
    private val ligatures = mapOf('æ' to "ae", 'œ' to "oe", 'ß' to "ss", 'ø' to "o", 'đ' to "d", 'ł' to "l", 'þ' to "th")

    /** Without case and accents. */
    internal fun fold(name: String): String {
        val folded = withoutAccents(name).lowercase().trim()
        return if (folded.any(ligatures::containsKey)) buildString { folded.forEach { append(ligatures[it] ?: it.toString()) } } else folded
    }

    fun sortKey(name: String): String {
        val folded = fold(name)
        val article = leadingArticles.firstOrNull { folded.startsWith(it) && folded.length > it.length } ?: return folded
        return folded.drop(article.length)
    }

    fun sectionTitle(name: String): String = sortKey(name).firstOrNull()?.takeIf { it.isLetter() }?.uppercase() ?: "#"

    /** Missing values go last in both directions. */
    private fun <Element, Value : Comparable<Value>> ordered(
        elements: List<Element>, ascending: Boolean, value: (Element) -> Value?, tie: (Element) -> String,
    ): List<Element> {
        class Keyed(val element: Element, val value: Value?, val tie: NumericText)
        return elements.map { Keyed(it, value(it), NumericText(sortKey(tie(it)))) }.sortedWith { left, right ->
            val order = when {
                left.value != null && right.value != null -> if (ascending) left.value.compareTo(right.value) else right.value.compareTo(left.value)
                left.value == null && right.value == null -> 0
                else -> if (left.value == null) 1 else -1
            }
            if (order != 0) order else left.tie.compareTo(right.tie)
        }.map { it.element }
    }

    private fun text(value: String?): NumericText? = value?.takeIf { it.isNotEmpty() }?.let { NumericText(sortKey(it)) }

    fun albums(albums: List<Album>, order: SortChoice<AlbumSortKey>): List<Album> {
        val title = { album: Album -> album.sortName ?: album.name }
        return when (order.key) {
            AlbumSortKey.Title -> ordered(albums, order.ascending, { text(title(it)) }, { it.artist.orEmpty() })
            AlbumSortKey.Artist -> ordered(albums, order.ascending, { text(it.artist) }, title)
            AlbumSortKey.Year -> ordered(albums, order.ascending, { album -> album.year?.takeIf { it > 0 } }, title)
            AlbumSortKey.DateAdded -> ordered(albums, order.ascending, { it.created }, title)
            AlbumSortKey.PlayCount -> ordered(albums, order.ascending, { album -> album.playCount?.takeIf { it > 0 } }, title)
            AlbumSortKey.LastPlayed -> ordered(albums, order.ascending, { it.played }, title)
        }
    }

    /** The arrivals are only needed for the order by date. */
    fun artists(artists: List<Artist>, order: SortChoice<ArtistSortKey>, arrivals: Map<String, Instant> = emptyMap()): List<Artist> = when (order.key) {
        ArtistSortKey.Name -> ordered(artists, order.ascending, { text(it.sortName ?: it.name) }, { it.id })
        ArtistSortKey.DateAdded -> ordered(artists, order.ascending, { arrivals[it.id] }, { it.sortName ?: it.name })
        ArtistSortKey.AlbumCount -> ordered(artists, order.ascending, { it.albumCount }, { it.sortName ?: it.name })
    }

    fun playlists(playlists: List<Playlist>, order: SortChoice<PlaylistSortKey>): List<Playlist> = when (order.key) {
        PlaylistSortKey.Name -> ordered(playlists, order.ascending, { text(it.name) }, { it.id })
        PlaylistSortKey.LastChanged -> ordered(playlists, order.ascending, { it.changed }, { it.name })
        PlaylistSortKey.SongCount -> ordered(playlists, order.ascending, { it.songCount ?: 0 }, { it.name })
    }

    /** Songs with the same value stay together as on their albums. For [SongSortKey.DateAdded] the newest come first. */
    fun songs(songs: List<Song>, order: SortChoice<SongSortKey>): List<Song> = songs(songs, order) { it }

    /** The same for things that hold a song, such as the places of a playlist. */
    fun <Item> songs(songs: List<Item>, order: SortChoice<SongSortKey>, song: (Item) -> Song): List<Item> {
        val value: (Song) -> NumericText? = when (order.key) {
            SongSortKey.Playlist -> return if (order.ascending) songs else songs.reversed()
            SongSortKey.DateAdded -> return if (order.ascending) songs.reversed() else songs
            SongSortKey.Title -> { it -> text(it.title) }
            SongSortKey.Artist -> { it -> text(it.artist) }
            SongSortKey.Album -> { it -> text(it.album) }
            SongSortKey.Year -> { it -> it.year?.takeIf { year -> year > 0 }?.let { year -> NumericText("$year") } }
        }
        class Keyed(val item: Item, val value: NumericText?, val place: AlbumPlace)
        return songs.map { Keyed(it, value(song(it)), AlbumPlace(song(it))) }.sortedWith { left, right ->
            val byValue = when {
                left.value != null && right.value != null -> if (order.ascending) left.value.compareTo(right.value) else right.value.compareTo(left.value)
                left.value == null && right.value == null -> 0
                else -> if (left.value == null) 1 else -1
            }
            if (byValue != 0) byValue else left.place.compareTo(right.place)
        }.map { it.item }
    }

    /** Where a song sits in the library: its album, and its place there. */
    private class AlbumPlace(song: Song) : Comparable<AlbumPlace> {
        private val album = NumericText(sortKey(song.album.orEmpty()))
        private val albumId = song.albumId.orEmpty()
        private val disc = song.discNumber ?: 1
        private val track = song.track ?: 0
        private val id = song.id

        override fun compareTo(other: AlbumPlace): Int =
            compareValuesBy(this, other, { it.album }, { it.albumId }, { it.disc }, { it.track }, { it.id })
    }
}

/** Text whose numbers count as numbers, so that 9 comes before 10. */
internal class NumericText(val value: String) : Comparable<NumericText> {
    override fun compareTo(other: NumericText): Int {
        val left = value
        val right = other.value
        var i = 0
        var j = 0
        while (i < left.length && j < right.length) {
            if (left[i].isAsciiDigit() && right[j].isAsciiDigit()) {
                val leftEnd = left.endOfNumber(i)
                val rightEnd = right.endOfNumber(j)
                val a = left.substring(i, leftEnd).trimStart('0')
                val b = right.substring(j, rightEnd).trimStart('0')
                val order = if (a.length != b.length) a.length.compareTo(b.length) else a.compareTo(b)
                if (order != 0) return order
                i = leftEnd
                j = rightEnd
            } else {
                if (left[i] != right[j]) return left[i].compareTo(right[j])
                i++
                j++
            }
        }
        return (left.length - i).compareTo(right.length - j)
    }

    override fun equals(other: Any?): Boolean = other is NumericText && compareTo(other) == 0
    override fun hashCode(): Int = value.replace(Regex("\\d+")) { it.value.trimStart('0') }.hashCode()

    private fun Char.isAsciiDigit() = this in '0'..'9'

    private fun String.endOfNumber(from: Int): Int {
        var end = from
        while (end < length && this[end].isAsciiDigit()) end++
        return end
    }
}
