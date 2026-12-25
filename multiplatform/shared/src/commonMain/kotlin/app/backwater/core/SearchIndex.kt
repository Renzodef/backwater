package app.backwater.core

import kotlin.math.abs

sealed interface SearchHit {
    val key: String
    val name: String

    data class OfArtist(val artist: Artist) : SearchHit {
        override val key get() = "artist." + artist.id
        override val name get() = artist.name
    }

    data class OfAlbum(val album: Album) : SearchHit {
        override val key get() = "album." + album.id
        override val name get() = album.name
    }

    data class OfPlaylist(val playlist: Playlist) : SearchHit {
        override val key get() = "playlist." + playlist.id
        override val name get() = playlist.name
    }

    data class OfSong(val song: Song) : SearchHit {
        override val key get() = "song." + song.id
        override val name get() = song.title
    }

    /** True for the artist, and for an album or a song of the artist. */
    fun isBy(artist: String): Boolean = SearchIndex.fold(artist) in SearchIndex.fold(if (this is OfArtist) name else artistName)
}

private val SearchHit.artistName: String
    get() = when (this) {
        is SearchHit.OfAlbum -> album.artist.orEmpty()
        is SearchHit.OfSong -> song.artist.orEmpty()
        else -> ""
    }

private val SearchHit.kindRank: Int
    get() = when (this) {
        is SearchHit.OfArtist -> 3
        is SearchHit.OfPlaylist -> 2
        is SearchHit.OfAlbum -> 1
        is SearchHit.OfSong -> 0
    }

private val SearchHit.playCount: Int
    get() = when (this) {
        is SearchHit.OfAlbum -> album.playCount ?: 0
        is SearchHit.OfSong -> song.playCount ?: 0
        else -> 0
    }

/** The names of the library, prepared once so that results follow every letter. */
class SearchIndex(
    artists: List<Artist> = emptyList(), albums: List<Album> = emptyList(), playlists: List<Playlist> = emptyList(), songs: List<Song> = emptyList(),
) {
    private class Entry(val hit: SearchHit) {
        val name = fold(hit.name)
        val artist = fold(hit.artistName)
    }

    private val entries = LinkedHashMap<String, Entry>()

    init {
        artists.forEach { add(entries, SearchHit.OfArtist(it)) }
        albums.forEach { add(entries, SearchHit.OfAlbum(it)) }
        playlists.forEach { add(entries, SearchHit.OfPlaylist(it)) }
        songs.forEach { add(entries, SearchHit.OfSong(it)) }
    }

    private fun add(target: MutableMap<String, Entry>, hit: SearchHit) {
        if (hit.key !in entries && hit.key !in target) target[hit.key] = Entry(hit)
    }

    /**
     * [extra] are answers of the server. The ones this index does not recognize go last, or are left out
     * when they were answers to another search.
     */
    fun hits(text: String, extra: SearchResults = SearchResults(), trustsExtra: Boolean = true): List<SearchHit> {
        val query = fold(text)
        if (query.isEmpty()) return emptyList()
        val words = query.split(' ').filter { it.isNotEmpty() }.map { " $it" }
        val more = LinkedHashMap<String, Entry>()
        extra.artists.forEach { add(more, SearchHit.OfArtist(it)) }
        extra.albums.forEach { add(more, SearchHit.OfAlbum(it)) }
        extra.songs.forEach { add(more, SearchHit.OfSong(it)) }
        val scored = entries.values.mapNotNull { entry -> score(entry, query, words)?.let { it to entry } } +
            more.values.mapNotNull { entry -> (score(entry, query, words) ?: if (trustsExtra) 1 else null)?.let { it to entry } }
        val counts = mutableMapOf<Int, Int>()
        return scored.sortedWith(
            compareByDescending<Pair<Int, Entry>> { it.first }.thenByDescending { it.second.hit.kindRank }
                .thenByDescending { it.second.hit.playCount }.thenBy { it.second.name }.thenBy { it.second.hit.key },
        ).mapNotNull { (_, entry) ->
            val rank = entry.hit.kindRank
            counts[rank] = (counts[rank] ?: 0) + 1
            entry.hit.takeIf { counts.getValue(rank) <= limits.getValue(rank) }
        }
    }

    /** The name that sounds most like this one, for words that were heard a little wrong. Null when none is close. */
    fun closest(text: String, isWanted: (SearchHit) -> Boolean = { true }): SearchHit? {
        val query = fold(text).replace(" ", "")
        if (query.length <= 3) return null
        val allowed = query.length / 4
        return entries.values.asSequence().filter { isWanted(it.hit) }
            .map { it.hit to it.name.replace(" ", "") }
            .filter { (_, name) -> abs(name.length - query.length) <= allowed }
            .map { (hit, name) -> hit to distance(name, query) }
            .filter { it.second <= allowed }
            .minWithOrNull(compareBy<Pair<SearchHit, Int>> { it.second }.thenByDescending { it.first.kindRank })?.first
    }

    companion object {
        /** How many letters have to be added, removed or replaced. */
        private fun distance(left: String, right: String): Int {
            val row = IntArray(right.length + 1) { it }
            for ((i, a) in left.withIndex()) {
                var diagonal = row[0]
                row[0] = i + 1
                for ((j, b) in right.withIndex()) {
                    val above = row[j + 1]
                    row[j + 1] = minOf(above + 1, row[j] + 1, diagonal + if (a == b) 0 else 1)
                    diagonal = above
                }
            }
            return row[right.length]
        }

        private val limits = mapOf(3 to 8, 2 to 8, 1 to 24, 0 to 40)

        private fun score(entry: Entry, query: String, words: List<String>): Int? {
            if (entry.name == query) return 100
            if (entry.name.startsWith(query)) return 80
            val name = " " + entry.name
            if (name.contains(" $query")) return 60
            if (words.all(name::contains)) return 50
            if (query.length > 1 && entry.name.contains(query)) return 40
            val everything = name + " " + entry.artist
            if (!words.all(everything::contains)) return null
            return if (words.any(name::contains)) 30 else 20
        }

        /** Without case, accents and punctuation. A name made only of signs keeps them. */
        internal fun fold(text: String): String {
            val plain = LibrarySort.fold(text)
            val words = plain.split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }
            return if (words.isEmpty()) plain else words.joinToString(" ")
        }

        /** Where the search text appears in a name, preferring the start of a word. */
        fun highlight(text: String, name: String): IntRange? {
            val query = text.trim()
            if (query.isEmpty()) return null
            // Letter by letter, so that positions still belong to the name as it is written.
            val plainName = name.map { withoutAccents(it.toString()).lowercase().firstOrNull() ?: it }.joinToString("")
            val plainQuery = withoutAccents(query).lowercase()
            val found = generateSequence(plainName.indexOf(plainQuery)) { plainName.indexOf(plainQuery, it + 1) }.takeWhile { it >= 0 }.toList()
            val start = found.firstOrNull { it == 0 || !plainName[it - 1].isLetter() } ?: found.firstOrNull() ?: return null
            return start until start + plainQuery.length
        }
    }
}
