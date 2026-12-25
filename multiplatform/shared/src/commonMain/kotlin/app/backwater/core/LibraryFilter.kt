package app.backwater.core

import kotlin.time.Clock
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant

enum class LibraryKind { Albums, Artists, Playlists }

/** Listed in the order in which they are shown. */
enum class LibraryFilter {
    Downloaded, NeverPlayed, NotPlayedLately;

    /** The server does not count how often a playlist was played. */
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

/** Several filters together narrow the choice down. */
private class FilterRule(filters: Set<LibraryFilter>) {
    private val needsDownload = LibraryFilter.Downloaded in filters
    private val isUnplayed = LibraryFilter.NeverPlayed in filters
    private val isQuiet = LibraryFilter.NotPlayedLately in filters

    val readsAlbums get() = isUnplayed || isQuiet

    fun allowsDownload(isDownloaded: Boolean) = !needsDownload || isDownloaded

    fun allows(playCount: Int, played: Instant?, quietSince: Instant): Boolean =
        (!isUnplayed || (playCount == 0 && played == null)) && (!isQuiet || (played != null && played < quietSince))
}

/** False when the server keeps no record of what was played. */
val List<Album>.hasPlayHistory: Boolean get() = any { (it.playCount ?: 0) > 0 || it.played != null }

fun List<Album>.filteredAlbums(filters: Set<LibraryFilter>, facts: LibraryFacts): List<Album> {
    if (filters.isEmpty()) return this
    val rule = FilterRule(filters)
    return filter {
        rule.allowsDownload(it.id in facts.downloadedAlbums) &&
            rule.allows(it.playCount ?: 0, it.played, facts.quietSince)
    }
}

fun List<Song>.filteredSongs(filters: Set<LibraryFilter>, facts: LibraryFacts): List<Song> {
    if (filters.isEmpty()) return this
    val rule = FilterRule(filters)
    return filter {
        rule.allowsDownload(it.id in facts.downloadedSongs) &&
            rule.allows(it.playCount ?: 0, it.played, facts.quietSince)
    }
}

/** The plays come from the artist's albums. */
fun List<Artist>.filteredArtists(filters: Set<LibraryFilter>, facts: LibraryFacts, albums: List<Album>): List<Artist> {
    if (filters.isEmpty()) return this
    val rule = FilterRule(filters)
    val byArtist = if (rule.readsAlbums) albums.groupBy { it.artistId } else emptyMap()
    return filter { artist ->
        // Without an album of their own nothing says whether they were played.
        val own = byArtist[artist.id].orEmpty()
        rule.allowsDownload(artist.id in facts.downloadedArtists) &&
            (!rule.readsAlbums || (own.isNotEmpty() && rule.allows(own.sumOf { it.playCount ?: 0 }, own.mapNotNull { it.played }.maxOrNull(), facts.quietSince)))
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

/** The filters that would show something. */
fun suggestedFilters(albums: List<Album>, facts: LibraryFacts): List<LibraryFilter> = buildList {
    if (facts.downloadedSongs.isNotEmpty() || facts.downloadedPlaylists.isNotEmpty()) add(LibraryFilter.Downloaded)
    if (facts.hasPlayHistory) {
        val unplayed = albums.filteredAlbums(setOf(LibraryFilter.NeverPlayed), facts).size
        if (unplayed in 1 until albums.size) add(LibraryFilter.NeverPlayed)
        if (albums.filteredAlbums(setOf(LibraryFilter.NotPlayedLately), facts).isNotEmpty()) add(LibraryFilter.NotPlayedLately)
    }
}
