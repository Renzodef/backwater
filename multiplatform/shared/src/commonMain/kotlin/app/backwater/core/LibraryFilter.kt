package app.backwater.core

import kotlin.time.Clock
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant

enum class LibraryKind { Albums, Artists, Playlists }

sealed interface LibraryFilter {
    data object Downloaded : LibraryFilter
    data object NeverPlayed : LibraryFilter
    data object NotPlayedLately : LibraryFilter
    data class Decade(val decade: Int) : LibraryFilter
    data class Genre(val genre: String) : LibraryFilter

    /** Playlists have no year or genre. */
    fun appliesTo(kind: LibraryKind): Boolean = kind != LibraryKind.Playlists || this == Downloaded
}

/** What the filters need to know besides the items themselves. */
data class LibraryFacts(
    val downloadedSongs: Set<String> = emptySet(),
    val downloadedAlbums: Set<String> = emptySet(),
    val downloadedArtists: Set<String> = emptySet(),
    val downloadedPlaylists: Set<String> = emptySet(),
    /** Without it there is no point in suggesting filters for what was or was not played. */
    val hasPlayHistory: Boolean = true,
    /** Music played before this moment counts as not played lately. */
    val quietSince: Instant = Clock.System.now() - 180.days,
)

/** Filters of the same sort widen the choice (1980s or 1990s), different sorts narrow it (jazz from the 1990s). */
private class FilterRule(filters: Set<LibraryFilter>, kind: LibraryKind) {
    private val used = filters.filter { it.appliesTo(kind) }
    private val needsDownload = LibraryFilter.Downloaded in used
    private val isUnplayed = LibraryFilter.NeverPlayed in used
    private val isQuiet = LibraryFilter.NotPlayedLately in used
    private val decades = used.filterIsInstance<LibraryFilter.Decade>().map { it.decade }.toSet()
    private val genres = used.filterIsInstance<LibraryFilter.Genre>().map { it.genre.lowercase() }.toSet()

    val readsAlbums get() = isUnplayed || isQuiet || decades.isNotEmpty() || genres.isNotEmpty()

    fun allowsDownload(isDownloaded: Boolean) = !needsDownload || isDownloaded

    fun allows(year: Int?, genre: String?): Boolean =
        (decades.isEmpty() || (year != null && year > 0 && year / 10 * 10 in decades)) && (genres.isEmpty() || genre?.lowercase() in genres)

    fun allows(playCount: Int, played: Instant?, quietSince: Instant): Boolean =
        (!isUnplayed || (playCount == 0 && played == null)) && (!isQuiet || (played != null && played < quietSince))
}

/** False when the server keeps no record of what was played. */
val List<Album>.hasPlayHistory: Boolean get() = any { (it.playCount ?: 0) > 0 || it.played != null }

fun List<Album>.filteredAlbums(filters: Set<LibraryFilter>, facts: LibraryFacts): List<Album> {
    if (filters.isEmpty()) return this
    val rule = FilterRule(filters, LibraryKind.Albums)
    return filter {
        rule.allowsDownload(it.id in facts.downloadedAlbums) && rule.allows(it.year, it.genre) &&
            rule.allows(it.playCount ?: 0, it.played, facts.quietSince)
    }
}

fun List<Song>.filteredSongs(filters: Set<LibraryFilter>, facts: LibraryFacts): List<Song> {
    if (filters.isEmpty()) return this
    val rule = FilterRule(filters, LibraryKind.Albums)
    return filter {
        rule.allowsDownload(it.id in facts.downloadedSongs) && rule.allows(it.year, it.genre) &&
            rule.allows(it.playCount ?: 0, it.played, facts.quietSince)
    }
}

/** Year, genre and plays come from the artist's albums. */
fun List<Artist>.filteredArtists(filters: Set<LibraryFilter>, facts: LibraryFacts, albums: List<Album>): List<Artist> {
    if (filters.isEmpty()) return this
    val rule = FilterRule(filters, LibraryKind.Artists)
    val byArtist = if (rule.readsAlbums) albums.groupBy { it.artistId } else emptyMap()
    return filter { artist ->
        val own = byArtist[artist.id].orEmpty()
        rule.allowsDownload(artist.id in facts.downloadedArtists) &&
            (!rule.readsAlbums || (own.any { rule.allows(it.year, it.genre) } &&
                rule.allows(own.sumOf { it.playCount ?: 0 }, own.mapNotNull { it.played }.maxOrNull(), facts.quietSince)))
    }
}

fun List<Playlist>.filteredPlaylists(filters: Set<LibraryFilter>, facts: LibraryFacts): List<Playlist> =
    if (LibraryFilter.Downloaded in filters) filter { it.id in facts.downloadedPlaylists } else this

/** Albums played often once and not heard for months. The same day always gives the same order. */
fun List<Album>.rediscovered(facts: LibraryFacts, limit: Int = 18): List<Album> {
    val quiet = LibrarySort.albums(filteredAlbums(setOf(LibraryFilter.NotPlayedLately), facts), SortChoice(AlbumSortKey.PlayCount, false)).take(limit * 3)
    val day = facts.quietSince.epochSeconds / 86_400
    return quiet.sortedBy { stableHash(it.id, day * 31 + 7) }.take(limit)
}

internal fun stableHash(text: String, seed: Long = -3750763034362895579): ULong =
    text.encodeToByteArray().fold(seed.toULong()) { hash, byte -> (hash xor (byte.toULong() and 0xffu)) * 1_099_511_628_211u }

/** The filters that would show something, most useful first. */
fun suggestedFilters(albums: List<Album>, facts: LibraryFacts, decadeLimit: Int = 6, genreLimit: Int = 8): List<LibraryFilter> = buildList {
    if (facts.downloadedSongs.isNotEmpty() || facts.downloadedPlaylists.isNotEmpty()) add(LibraryFilter.Downloaded)
    if (facts.hasPlayHistory) {
        val unplayed = albums.filteredAlbums(setOf(LibraryFilter.NeverPlayed), facts).size
        if (unplayed in 1 until albums.size) add(LibraryFilter.NeverPlayed)
        if (albums.filteredAlbums(setOf(LibraryFilter.NotPlayedLately), facts).isNotEmpty()) add(LibraryFilter.NotPlayedLately)
    }
    val decades = albums.mapNotNull { album -> album.year?.takeIf { it > 0 } }.groupingBy { it / 10 * 10 }.eachCount()
    if (decades.size > 1) {
        val most = decades.entries.sortedWith(compareByDescending<Map.Entry<Int, Int>> { it.value }.thenByDescending { it.key })
        addAll(most.take(decadeLimit).map { it.key }.sortedDescending().map(LibraryFilter::Decade))
    }
    val genres = albums.mapNotNull { album -> album.genre?.takeIf { it.isNotEmpty() } }.groupBy { it.lowercase() }
    if (genres.size > 1) {
        val most = genres.entries.sortedWith(compareByDescending<Map.Entry<String, List<String>>> { it.value.size }.thenBy { it.key })
        addAll(most.take(genreLimit).map { LibraryFilter.Genre(it.value.first()) })
    }
}
