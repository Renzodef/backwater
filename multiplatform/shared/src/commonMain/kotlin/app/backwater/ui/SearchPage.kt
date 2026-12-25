package app.backwater.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.backwater.app.CoverDetail
import app.backwater.core.Album
import app.backwater.core.LibraryFilter
import app.backwater.core.SearchHit
import app.backwater.core.SearchIndex
import app.backwater.core.SearchResults
import app.backwater.core.SubsonicError
import app.backwater.core.filteredAlbums
import app.backwater.core.filteredArtists
import app.backwater.core.filteredPlaylists
import app.backwater.core.filteredSongs
import app.backwater.core.LibraryFacts
import app.backwater.design.Chip
import app.backwater.design.Icons
import app.backwater.design.IconButton
import app.backwater.design.LoadingRow
import app.backwater.design.Placeholder
import app.backwater.design.Space
import app.backwater.design.Theme
import app.backwater.resources.*
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import org.jetbrains.compose.resources.stringResource

/** Names on the device follow every letter, and the server adds what it knows. */
@Composable
fun SearchPage(page: Page.Search, bottom: Dp) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val needle = router.needle
    var answer by remember { mutableStateOf(SearchResults()) }
    var answered by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(needle, model.isOffline) {
        if (needle.isEmpty() || answered == needle) return@LaunchedEffect
        if (!model.isOffline) {
            delay(300.milliseconds)
            try {
                answer = model.library.search(needle)
            } catch (_: SubsonicError) {
                // What the device knows is still there.
            }
        }
        answered = needle
    }
    val focus = LocalFocusManager.current
    LaunchedEffect(page) { snapshotFlow { page.list.isScrollInProgress }.collect { if (it && router.isSearchFocused) focus.clearFocus() } }
    val filters = router.filters
    val facts = remember(filters, model.downloads.lists, model.usesPlayHistory) { model.facts(filters) }
    val found = remember(needle, answer, answered, model.visibleAlbums, model.visibleArtists, model.visiblePlaylists, model.library.starred) { model.hits(needle, answer, answered == needle) }
    val hits = remember(found, filters, facts) { found.filter { it.passes(filters, facts, model.visibleAlbums) } }
    PageFrame(page, needle, bottom, hasBack = false) {
        // While typing they are right above the field.
        if (filters.isNotEmpty() && !router.isSearchFocused) item("filters") {
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = Space.screen, vertical = Space.small), Arrangement.spacedBy(Space.small)) {
                for (filter in filters.sorted()) Chip(filter.text(), true, icon = Icons.Close) { router.toggle(filter) }
            }
        }
        if (hits.isEmpty()) item("empty") {
            if (answered != needle) LoadingRow() else Placeholder(Icons.Search, stringResource(Res.string.no_results, needle))
        }
        items(hits, { it.key }) { Hit(it, needle) }
    }
}

private fun SearchHit.passes(filters: Set<LibraryFilter>, facts: LibraryFacts, albums: List<Album>): Boolean = filters.isEmpty() || when (this) {
    is SearchHit.OfArtist -> listOf(artist).filteredArtists(filters, facts, albums).isNotEmpty()
    is SearchHit.OfAlbum -> listOf(album).filteredAlbums(filters, facts).isNotEmpty()
    is SearchHit.OfSong -> listOf(song).filteredSongs(filters, facts).isNotEmpty()
    // Nobody knows how often a playlist was played, so most filters leave them out.
    is SearchHit.OfPlaylist -> filters == setOf(LibraryFilter.Downloaded) && listOf(playlist).filteredPlaylists(filters, facts).isNotEmpty()
}

@Composable
private fun Hit(hit: SearchHit, text: String) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val name = if (hit is SearchHit.OfPlaylist) hit.playlist.title() else hit.name
    val cover = when (hit) {
        is SearchHit.OfArtist -> model.library.cover(hit.artist)
        is SearchHit.OfAlbum -> hit.album.coverArt
        is SearchHit.OfPlaylist -> hit.playlist.coverArt
        is SearchHit.OfSong -> hit.song.coverArt
    }
    val detail = when (hit) {
        is SearchHit.OfArtist -> hit.artist.albumCount?.takeIf { it > 0 }?.let { count(Res.plurals.hit_artist, it) } ?: stringResource(Res.string.artist)
        is SearchHit.OfAlbum -> stringResource(Res.string.hit_album, hit.album.artist.orEmpty())
        is SearchHit.OfPlaylist -> count(Res.plurals.hit_playlist, hit.playlist.songCount ?: 0)
        is SearchHit.OfSong -> stringResource(Res.string.hit_song, hit.song.artist.orEmpty())
    }
    fun play() = when (hit) {
        is SearchHit.OfArtist -> model.play(hit.artist)
        is SearchHit.OfAlbum -> model.play(hit.album)
        is SearchHit.OfPlaylist -> model.play(hit.playlist)
        is SearchHit.OfSong -> model.play(listOf(hit.song))
    }
    LibraryRow(
        {
            when (hit) {
                is SearchHit.OfArtist -> router.open(hit.artist)
                is SearchHit.OfAlbum -> router.open(hit.album)
                is SearchHit.OfPlaylist -> router.open(hit.playlist)
                is SearchHit.OfSong -> play()
            }
        },
        {
            when (hit) {
                is SearchHit.OfArtist -> ArtistItems(hit.artist)
                is SearchHit.OfAlbum -> AlbumItems(hit.album)
                is SearchHit.OfPlaylist -> PlaylistItems(hit.playlist)
                is SearchHit.OfSong -> SongItems(hit.song)
            }
        },
        { Artwork(cover, CoverDetail.Thumbnail, Modifier.size(50.dp), if (hit is SearchHit.OfPlaylist) 12.dp else 5.dp, isCircle = hit is SearchHit.OfArtist) },
        {
            val part = remember(text, name) { SearchIndex.highlight(text, name) }
            val accent = Theme.colors.accent
            Text(
                buildAnnotatedString {
                    if (part == null) append(name) else {
                        append(name.substring(0, part.first))
                        withStyle(SpanStyle(accent, fontWeight = FontWeight.SemiBold)) { append(name.substring(part.first, minOf(part.last + 1, name.length))) }
                        append(name.substring(minOf(part.last + 1, name.length)))
                    }
                },
                color = Theme.colors.ink, style = Theme.letters.body, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        },
        detail, 62.dp,
    ) { IconButton(Icons.Play, stringResource(Res.string.play_name, name), iconSize = 16.dp, onClick = ::play) }
}
