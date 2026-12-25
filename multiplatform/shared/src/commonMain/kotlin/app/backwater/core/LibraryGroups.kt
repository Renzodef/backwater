package app.backwater.core

import kotlin.time.Instant
import kotlinx.datetime.TimeZone
import kotlinx.datetime.TimeZoneContext
import kotlinx.datetime.number
import kotlinx.datetime.toLocalDateTime

/** The heading above a run of items that belong together in the current order. */
sealed interface GroupTitle {
    /** What the scale at the right edge spells out. Months are only dots there, and show in full beside the finger. */
    val mark: String?
        get() = when (this) {
            is Letter -> letter
            is Year -> year.toString()
            else -> null
        }

    data class Letter(val letter: String) : GroupTitle
    data class Month(val year: Int, val month: Int) : GroupTitle
    data class Year(val year: Int) : GroupTitle
    data object UnknownDate : GroupTitle
    data object NeverPlayed : GroupTitle
}

/** The title is null when the order has no natural headings, such as the number of plays. */
data class LibraryGroup<Item>(val title: GroupTitle?, val items: List<Item>)

object LibraryGroups {
    /** Splits items that are already in order. Equal headings that are not next to each other stay apart. */
    private fun <Item> split(items: List<Item>, title: (Item) -> GroupTitle?): List<LibraryGroup<Item>> {
        val result = mutableListOf<Pair<GroupTitle?, MutableList<Item>>>()
        for (item in items) {
            val heading = title(item)
            if (result.isNotEmpty() && result.last().first == heading) result.last().second += item else result += heading to mutableListOf(item)
        }
        return result.map { LibraryGroup(it.first, it.second) }
    }

    fun albums(albums: List<Album>, key: AlbumSortKey, zone: TimeZone = TimeZoneContext.System.currentTimeZone()): List<LibraryGroup<Album>> = split(albums) { album ->
        when (key) {
            AlbumSortKey.Title -> letter(album.sortName ?: album.name)
            AlbumSortKey.Artist -> letter(album.artist.orEmpty())
            AlbumSortKey.Year -> album.year?.takeIf { it > 0 }?.let(GroupTitle::Year) ?: GroupTitle.UnknownDate
            AlbumSortKey.DateAdded -> album.created?.let { month(it, zone) } ?: GroupTitle.UnknownDate
            AlbumSortKey.LastPlayed -> album.played?.let { month(it, zone) } ?: GroupTitle.NeverPlayed
            AlbumSortKey.PlayCount -> null
        }
    }

    fun artists(
        artists: List<Artist>, key: ArtistSortKey, arrivals: Map<String, Instant> = emptyMap(), zone: TimeZone = TimeZoneContext.System.currentTimeZone(),
    ): List<LibraryGroup<Artist>> = split(artists) { artist ->
        when (key) {
            ArtistSortKey.Name -> letter(artist.sortName ?: artist.name)
            ArtistSortKey.DateAdded -> arrivals[artist.id]?.let { month(it, zone) } ?: GroupTitle.UnknownDate
            ArtistSortKey.AlbumCount -> null
        }
    }

    private fun letter(name: String): GroupTitle = GroupTitle.Letter(LibrarySort.sectionTitle(name))

    private fun month(date: Instant, zone: TimeZone): GroupTitle = date.toLocalDateTime(zone).let { GroupTitle.Month(it.year, it.month.number) }
}
