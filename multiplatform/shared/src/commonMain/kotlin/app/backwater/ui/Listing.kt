package app.backwater.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.backwater.app.CoverDetail
import app.backwater.app.CoverSize
import app.backwater.core.Album
import app.backwater.core.AlbumSortKey
import app.backwater.core.Artist
import app.backwater.core.ArtistSortKey
import app.backwater.core.GroupTitle
import app.backwater.core.LibraryFacts
import app.backwater.core.LibraryFilter
import app.backwater.core.LibraryGroup
import app.backwater.core.LibraryGroups
import app.backwater.core.LibraryKind
import app.backwater.core.LibrarySort
import app.backwater.core.Playlist
import app.backwater.core.SortChoice
import app.backwater.core.arrivals
import app.backwater.core.filteredAlbums
import app.backwater.core.filteredArtists
import app.backwater.core.filteredPlaylists
import app.backwater.core.suggestedFilters
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

val CoverSize.showsNames: Boolean get() = this == CoverSize.Large || this == CoverSize.Medium

val CoverSize.spacing: Dp
    get() = when (this) {
        CoverSize.List, CoverSize.Large -> 16.dp
        CoverSize.Medium -> 14.dp
        CoverSize.Small -> 8.dp
        CoverSize.Wall -> 4.dp
    }

val CoverSize.detail: CoverDetail get() = if (showsNames) CoverDetail.Medium else CoverDetail.Thumbnail

/** Phones have a fixed number of columns. Wider windows fit as many as they can. */
fun CoverSize.columns(width: Dp, isCompact: Boolean): Int = when {
    this == CoverSize.List -> 1
    isCompact -> {
        val count = when (this) {
            CoverSize.Large -> 2
            CoverSize.Medium -> 3
            CoverSize.Small -> 4
            else -> 6
        }
        maxOf(count, (width.value / 393 * count).roundToInt())
    }
    else -> {
        val ideal = when (this) {
            CoverSize.Large -> 210
            CoverSize.Medium -> 150
            CoverSize.Small -> 104
            else -> 68
        }
        maxOf(2, ((width + spacing).value / (ideal + spacing.value)).toInt())
    }
}

/** The next size when two fingers move apart or together. */
fun CoverSize.zoomed(isLarger: Boolean): CoverSize? {
    val sizes = listOf(CoverSize.Large, CoverSize.Medium, CoverSize.Small, CoverSize.Wall)
    val place = sizes.indexOf(this)
    return if (place < 0) null else sizes.getOrNull(place + if (isLarger) -1 else 1)
}

/** One line of the main screen. Everything scrolls in a single list, so any line can be reached at once. */
sealed interface LibraryLine {
    val key: String

    data class Heading(val title: GroupTitle, val number: Int) : LibraryLine {
        override val key get() = "heading.$number"
    }

    data class Covers(val albums: List<Album>, val columns: Int) : LibraryLine {
        override val key get() = "covers.$columns.${albums.first().id}"
    }

    data class OfAlbum(val album: Album) : LibraryLine {
        override val key get() = "album.${album.id}"
    }

    data class OfArtist(val artist: Artist) : LibraryLine {
        override val key get() = "artist.${artist.id}"
    }

    data class OfPlaylist(val playlist: Playlist) : LibraryLine {
        override val key get() = "playlist.${playlist.id}"
    }
}

/** A place to jump to: the first line of a month, a year or a letter. */
data class Stop(val title: GroupTitle, val line: Int)

class Listing(
    val kind: LibraryKind = LibraryKind.Albums, val filters: Set<LibraryFilter> = emptySet(), val suggestions: List<LibraryFilter> = emptyList(),
    val count: Int = 0, val lines: List<LibraryLine> = emptyList(), val stops: List<Stop> = emptyList(),
) {
    data class Request(
        val kind: LibraryKind, val filters: Set<LibraryFilter>, val facts: LibraryFacts, val albums: List<Album>, val artists: List<Artist>, val playlists: List<Playlist>,
        val albumOrder: SortChoice<AlbumSortKey>, val artistOrder: SortChoice<ArtistSortKey>, val size: CoverSize, val columns: Int,
    )

    companion object {
        fun of(request: Request): Listing {
            val lines = mutableListOf<LibraryLine>()
            val stops = mutableListOf<Stop>()
            fun <Item> lay(groups: List<LibraryGroup<Item>>, hasHeadings: Boolean = needsHeadings(groups), cut: (List<Item>) -> List<LibraryLine>) {
                for (group in groups) {
                    val title = group.title
                    if (title != null && groups.size > 1) stops += Stop(title, lines.size)
                    if (title != null && hasHeadings) lines += LibraryLine.Heading(title, stops.size)
                    lines += cut(group.items)
                }
            }
            val count = when (request.kind) {
                LibraryKind.Albums -> {
                    val albums = LibrarySort.albums(request.albums.filteredAlbums(request.filters, request.facts), request.albumOrder)
                    val groups = LibraryGroups.albums(albums, request.albumOrder.key)
                    val columns = request.columns
                    when {
                        request.size == CoverSize.List -> lay(groups) { items -> items.map(LibraryLine::OfAlbum) }
                        !request.size.showsNames && needsHeadings(groups) -> lay(groups) { items -> items.chunked(columns) { LibraryLine.Covers(it.toList(), columns) } }
                        else -> {
                            // Few large covers read better as one grid. Many small ones need the headings.
                            for (row in albums.chunked(columns)) lines += LibraryLine.Covers(row, columns)
                            var first = 0
                            if (groups.size > 1) for (group in groups) {
                                group.title?.let { stops += Stop(it, first / columns) }
                                first += group.items.size
                            }
                        }
                    }
                    albums.size
                }
                LibraryKind.Artists -> {
                    val arrivals = if (request.artistOrder.key == ArtistSortKey.DateAdded) request.albums.arrivals else emptyMap()
                    val artists = LibrarySort.artists(request.artists.filteredArtists(request.filters, request.facts, request.albums), request.artistOrder, arrivals)
                    lay(LibraryGroups.artists(artists, request.artistOrder.key, arrivals)) { items -> items.map(LibraryLine::OfArtist) }
                    artists.size
                }
                LibraryKind.Playlists -> {
                    val playlists = request.playlists.filteredPlaylists(request.filters, request.facts)
                    playlists.mapTo(lines, LibraryLine::OfPlaylist)
                    playlists.size
                }
            }
            return Listing(request.kind, request.filters, suggestedFilters(request.albums, request.facts), count, lines, stops)
        }

        /** A single heading would only repeat what the order already says, and a heading for every item is noise. */
        private fun needsHeadings(groups: List<LibraryGroup<*>>): Boolean = groups.size > 1 && groups.sumOf { it.items.size } >= groups.size * 2
    }
}

/** Made away from the screen, because sorting thousands of albums takes a moment. Null until the first one is ready. */
@Composable
fun rememberListing(columns: Int): Listing? {
    val model = LocalModel.current
    val router = LocalRouter.current
    val preferences = model.preferences
    val filters = router.filtersInUse
    val facts = remember(filters, model.downloads.lists, model.usesPlayHistory, model.isOffline, preferences.downloadsFavorites) { model.facts(filters) }
    val request = Listing.Request(
        router.kind, filters, facts, model.visibleAlbums, model.visibleArtists, model.visiblePlaylists,
        preferences.albumOrder, preferences.artistOrder, preferences.coverSize, columns,
    )
    LaunchedEffect(request) { if (request != router.listing?.first) router.listing = request to withContext(Dispatchers.Default) { Listing.of(request) } }
    return router.listing?.second
}
