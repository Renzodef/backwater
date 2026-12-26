package app.backwater.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import app.backwater.app.CoverDetail
import app.backwater.app.CoverSize
import app.backwater.core.Album
import app.backwater.core.AlbumSortKey
import app.backwater.core.Artist
import app.backwater.core.ArtistSortKey
import app.backwater.core.LibraryFilter
import app.backwater.core.LibraryKind
import app.backwater.core.Playlist
import app.backwater.core.PlaylistSortKey
import app.backwater.core.SortChoice
import app.backwater.design.Chip
import app.backwater.design.Eyebrow
import app.backwater.design.Hairline
import app.backwater.design.IconButton
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.LoadingRow
import app.backwater.design.Placeholder
import app.backwater.design.Radius
import app.backwater.design.Space
import app.backwater.design.TextButton
import app.backwater.design.Theme
import app.backwater.design.pressable
import app.backwater.resources.*
import kotlinx.coroutines.launch
import org.jetbrains.compose.resources.stringResource

/** What stands above the lines of the library: date, names of the three parts, order. */
internal const val HEADER = 3

/** The main screen: what was played, when the server knows, then the whole library in one list. */
@Composable
fun LibraryScreen(bottom: Dp) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val isCompact = LocalCompact.current
    val size = model.preferences.coverSize
    val columns = size.columns(maxWidth - Space.screen * 2, isCompact)
    val listing = rememberListing(columns)
    val insets = WindowInsets.safeDrawing.asPaddingValues()
    LazyColumn(
        Modifier.fillMaxSize().then(if (router.kind == LibraryKind.Albums) Modifier.pinchesCovers() else Modifier), router.library,
        PaddingValues(top = insets.calculateTopPadding() + Space.small, bottom = bottom + Space.large),
    ) {
        item("top") { LibraryTop() }
        item("kinds") { Kinds() }
        item("controls") { Controls(listing) }
        if (listing == null || listing.kind != router.kind) {
            item("loading") { LoadingRow() }
        } else {
            if (listing.lines.isEmpty()) item("empty") { Nothing(listing) }
            items(listing.lines, { it.key }, { it::class }) { line -> LineOfLibrary(line, size) }
        }
    }
    if (listing != null) {
        ListingBar(listing, insets.calculateTopPadding())
        EndButton(router.library, bottom)
        if (listing.stops.size > 3 && listing.count > 40 && router.kind == listing.kind) JumpRail(listing, insets.calculateTopPadding() + 60.dp, bottom)
    }
}

/** Two fingers move from one size of covers to the next. */
@Composable
private fun Modifier.pinchesCovers(): Modifier {
    val model = rememberUpdatedState(LocalModel.current)
    val touch = LocalHapticFeedback.current
    return pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            var zoom = 1f
            do {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                if (event.changes.count { it.pressed } > 1) {
                    zoom *= event.calculateZoom()
                    event.changes.forEach { it.consume() }
                    if (zoom > 1.35f || zoom < 0.74f) {
                        val next = model.value.preferences.coverSize.zoomed(isLarger = zoom > 1)
                        if (next != null) {
                            model.value.change { it.copy(coverSize = next) }
                            touch.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        }
                        zoom = 1f
                    }
                }
            } while (event.changes.any { it.pressed })
        }
    }
}

@Composable
private fun LibraryTop() = Column {
    val model = LocalModel.current
    val router = LocalRouter.current
    val rows = HistoryRow.entries.map { it to model.albums(it) }.filter { it.second.isNotEmpty() }
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(start = Space.screen, end = Space.small), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { if (rows.isEmpty()) Eyebrow(today()) else RowTitle(rows.first().first) }
        IconButton(Icons.Gear, stringResource(Res.string.settings)) { router.openSettings() }
    }
    AnimatedVisibility(model.isOffline) { OfflineNote() }
    rows.forEachIndexed { index, (row, albums) ->
        if (index > 0) RowTitle(row, Modifier.padding(horizontal = Space.screen))
        LazyRow(Modifier.fillMaxWidth().padding(top = Space.small, bottom = Space.standard), contentPadding = PaddingValues(horizontal = Space.screen), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            items(albums, { it.id }) { AlbumTile(it, CoverSize.Medium, Modifier.width(104.dp)) }
        }
    }
}

@Composable
private fun RowTitle(row: HistoryRow, modifier: Modifier = Modifier) {
    val router = LocalRouter.current
    Row(
        modifier.heightIn(min = 32.dp).pressable { router.open(Page.OfShelf(row)) }.semantics { heading() }, Arrangement.spacedBy(Space.tight), Alignment.CenterVertically,
    ) {
        Eyebrow(stringResource(row.title))
        Icon(Icons.ChevronRight, null, Modifier.size(12.dp), Theme.colors.inkSoft)
    }
}

fun app.backwater.app.AppModel.albums(row: HistoryRow): List<Album> = when (row) {
    HistoryRow.Recent -> recentlyPlayed
    HistoryRow.Most -> mostPlayed
    HistoryRow.Rediscover -> rediscover
}

@Composable
private fun OfflineNote() {
    val isChosen = LocalModel.current.preferences.isOffline
    Row(
        Modifier.fillMaxWidth().padding(horizontal = Space.screen, vertical = Space.small).background(Theme.colors.raised, RoundedCornerShape(Radius.card)).padding(Space.standard),
        Arrangement.spacedBy(Space.medium), Alignment.CenterVertically,
    ) {
        Icon(if (isChosen) Icons.Airplane else Icons.NoConnection, null, Modifier.size(20.dp), Theme.colors.inkSoft)
        Line(stringResource(if (isChosen) Res.string.offline_on else Res.string.offline_unreachable), Theme.letters.detail, Theme.colors.inkSoft, maxLines = 3)
    }
}

@Composable
private fun Kinds() {
    val router = LocalRouter.current
    val colors = Theme.colors
    val titles = LibraryKind.entries.map { stringResource(it.title) }
    val measurer = rememberTextMeasurer()
    val display = Theme.letters.display
    BoxWithConstraints {
        // All three belong on the screen. Only with very large text is there no way but to scroll.
        val needed = with(LocalDensity.current) { titles.sumOf { measurer.measure(it, display).size.width }.toDp() }
        val scale = ((maxWidth - Space.screen * 4 - 2.dp) / needed).coerceIn(0.7f, 1f)
        val style = display.copy(fontSize = display.fontSize * scale)
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = Space.screen), Arrangement.spacedBy(Space.screen)) {
            for (kind in LibraryKind.entries) {
                val isSelected = kind == router.kind
                val color by animateColorAsState(if (isSelected) colors.ink else colors.inkFaint)
                Box(Modifier.heightIn(min = 48.dp).pressable(0.98f) { router.show(kind) }.semantics { selected = isSelected }, Alignment.CenterStart) {
                    Line(titles[kind.ordinal], style, color)
                }
            }
        }
    }
}

@Composable
private fun Controls(listing: Listing?) = Column(Modifier.padding(bottom = Space.small)) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val order = model.libraryOrder
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(start = Space.screen, end = Space.small), verticalAlignment = Alignment.CenterVertically) {
        if (order != null) OrderButton {
            val name = stringResource(order)
            if (router.kind == LibraryKind.Playlists) name else "${grouped(listing?.takeIf { it.kind == router.kind }?.count ?: 0)}, $name"
        }
        Spacer(Modifier.weight(1f))
        if (router.kind == LibraryKind.Playlists && !model.isOffline) {
            IconButton(Icons.Plus, stringResource(Res.string.new_playlist)) { router.question = Question.NewPlaylist(emptyList()) }
        }
    }
    if (router.filtersInUse.isNotEmpty()) {
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = Space.screen, vertical = Space.small), Arrangement.spacedBy(Space.small)) {
            for (filter in router.filtersInUse.sorted()) Chip(filter.text(), true, icon = Icons.Close) { router.toggle(filter) }
        }
    }
    DownloadsStatus()
}

/** Shows the order and opens the menu that changes it. The size of the covers is in the settings. */
@Composable
private fun OrderButton(text: @Composable () -> String) {
    val menu = rememberMenu()
    val label = stringResource(Res.string.order_and_filters)
    WithMenu(menu, { ListingMenu() }) {
        Row(Modifier.heightIn(min = 40.dp).pressable(label = label) { menu.open() }, Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
            Line(text(), Theme.letters.detail, Theme.colors.inkSoft)
            Icon(Icons.ChevronDown, null, Modifier.size(12.dp), Theme.colors.inkSoft)
        }
    }
}

@Composable
private fun MenuScope.ListingMenu() {
    val model = LocalModel.current
    val router = LocalRouter.current
    val preferences = model.preferences
    MenuTitle(stringResource(Res.string.sort_by))
    when (router.kind) {
        LibraryKind.Albums -> SortItems(AlbumSortKey.entries.filter { !it.needsHistory || model.usesPlayHistory }, preferences.albumOrder, { stringResource(it.title) }, AlbumSortKey::startsAscending) { order ->
            model.change { it.copy(albumOrder = order) }
        }
        LibraryKind.Artists -> SortItems(ArtistSortKey.entries, preferences.artistOrder, { stringResource(it.title) }, ArtistSortKey::startsAscending) { order -> model.change { it.copy(artistOrder = order) } }
        LibraryKind.Playlists -> SortItems(PlaylistSortKey.entries, preferences.playlistOrder, { stringResource(it.title) }, PlaylistSortKey::startsAscending) { order ->
            model.change { it.copy(playlistOrder = order) }
        }
    }
    val filters = router.usefulFilters.filter { it.appliesTo(router.kind) }
    if (filters.isEmpty()) return
    MenuSeparator()
    MenuTitle(stringResource(Res.string.show_only))
    for (filter in filters) MenuItem(filter.text(), isOn = filter in router.filters) { router.toggle(filter) }
}

/** Choosing another key starts with its usual direction. */
@Composable
fun <Key> MenuScope.SortItems(keys: List<Key>, choice: SortChoice<Key>, title: @Composable (Key) -> String, startsAscending: (Key) -> Boolean, onChange: (SortChoice<Key>) -> Unit) {
    for (key in keys) MenuItem(title(key), isOn = key == choice.key, staysOpen = key == choice.key) { if (key != choice.key) onChange(SortChoice(key, startsAscending(key))) }
    MenuSeparator()
    MenuItem(stringResource(Res.string.ascending), isOn = choice.ascending) { onChange(choice.copy(ascending = true)) }
    MenuItem(stringResource(Res.string.descending), isOn = !choice.ascending) { onChange(choice.copy(ascending = false)) }
}

/** What is on the device and what is still arriving. Shown with the filter for downloads, or when something needs attention. */
@Composable
private fun DownloadsStatus() {
    val model = LocalModel.current
    val router = LocalRouter.current
    val downloads = model.downloads
    val isManaging = LibraryFilter.Downloaded in router.filtersInUse && downloads.lists.songs.isNotEmpty()
    val running = downloads.progress.size
    val failed = downloads.failed.size
    if (!isManaging && running == 0 && failed == 0) return
    Column(
        Modifier.fillMaxWidth().padding(horizontal = Space.screen, vertical = Space.small).background(Theme.colors.raised, RoundedCornerShape(Radius.card))
            .padding(horizontal = Space.standard, vertical = Space.small),
    ) {
        @Composable
        fun StatusRow(text: String, action: String? = null, onAction: () -> Unit = {}) = Row(Modifier.fillMaxWidth().heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
            Line(text, Theme.letters.detail, Theme.colors.inkSoft, Modifier.weight(1f), maxLines = 2)
            if (action != null) TextButton(action, onClick = onAction)
        }
        if (isManaging) {
            StatusRow("${count(Res.plurals.songs, downloads.lists.songs.size)}, ${bytes(downloads.index.totalBytes)}", stringResource(Res.string.remove_all)) { router.question = Question.RemoveDownloads }
        }
        if (running > 0) StatusRow(if (model.isWaitingForWifi) stringResource(Res.string.waiting_for_wifi) else count(Res.plurals.downloads_running, running))
        if (failed > 0) StatusRow(count(Res.plurals.downloads_failed, failed), stringResource(Res.string.retry)) { downloads.retryFailed() }
    }
}

// Lines

@Composable
private fun LineOfLibrary(line: LibraryLine, size: CoverSize) = when (line) {
    is LibraryLine.Heading -> Line(
        line.title.text(), Theme.letters.heading, Theme.colors.ink, Modifier.padding(start = Space.screen, end = Space.screen, top = Space.standard, bottom = Space.small).semantics { heading() },
    )
    is LibraryLine.Covers -> CoversLine(line.albums, line.columns, size)
    is LibraryLine.OfAlbum -> AlbumRow(line.album)
    is LibraryLine.OfArtist -> ArtistRow(line.artist)
    is LibraryLine.OfPlaylist -> PlaylistRow(line.playlist)
}

@Composable
fun CoversLine(albums: List<Album>, columns: Int, size: CoverSize, showsArtist: Boolean = true) = Row(
    Modifier.fillMaxWidth().padding(horizontal = Space.screen).padding(bottom = if (size.showsNames) Space.standard + 2.dp else size.spacing), Arrangement.spacedBy(size.spacing),
) {
    for (album in albums) AlbumTile(album, size, Modifier.weight(1f), showsArtist)
    // Keeps the last covers of a group as large as the others.
    repeat(columns - albums.size) { Spacer(Modifier.weight(1f)) }
}

@Composable
fun AlbumTile(album: Album, size: CoverSize, modifier: Modifier = Modifier, showsArtist: Boolean = true) {
    val router = LocalRouter.current
    val menu = rememberMenu()
    val label = listOfNotNull(album.name, album.artist).joinToString(", ")
    WithMenu(menu, { AlbumItems(album) }, modifier) {
        Column(Modifier.opensMenu(menu).pressable(onLongClick = { menu.open() }) { router.open(album) }.clearAndSetSemantics { contentDescription = label }) {
            Artwork(album.coverArt, size.detail, Modifier.fillMaxWidth(), if (size == CoverSize.Wall) 3.dp else 5.dp)
            if (size.showsNames) {
                Line(album.name, Theme.letters.footnote.copy(fontWeight = Theme.letters.name.fontWeight), Theme.colors.ink, Modifier.padding(top = 6.dp))
                Line(if (showsArtist) album.artist.orEmpty() else album.year?.takeIf { it > 0 }?.toString().orEmpty(), Theme.letters.caption, Theme.colors.inkSoft, Modifier.padding(top = 1.dp))
            }
        }
    }
}

/** Cover, two lines of text and something at the end, with a line below. */
@Composable
fun LibraryRow(
    onClick: () -> Unit, menu: @Composable MenuScope.() -> Unit, cover: @Composable () -> Unit, title: @Composable () -> Unit, detail: String?, indent: Dp,
    modifier: Modifier = Modifier, end: @Composable () -> Unit = {},
) {
    val state = rememberMenu()
    WithMenu(state, menu, modifier.fillMaxWidth()) {
        Column(Modifier.opensMenu(state).pressable(0.99f, onLongClick = { state.open() }, onClick = onClick).padding(horizontal = Space.screen)) {
            Row(Modifier.fillMaxWidth().padding(vertical = Space.small), Arrangement.spacedBy(Space.medium), Alignment.CenterVertically) {
                cover()
                Column(Modifier.weight(1f), Arrangement.spacedBy(Space.hair)) {
                    title()
                    if (detail != null) Line(detail, Theme.letters.detail, Theme.colors.inkSoft)
                }
                end()
            }
            Hairline(Modifier.padding(start = indent))
        }
    }
}

@Composable
private fun AlbumRow(album: Album) {
    val router = LocalRouter.current
    LibraryRow(
        { router.open(album) }, { AlbumItems(album) }, { Artwork(album.coverArt, CoverDetail.Thumbnail, Modifier.size(56.dp), 4.dp) },
        { Line(album.name, Theme.letters.body, Theme.colors.ink) }, album.artist, 68.dp,
    ) { album.year?.takeIf { it > 0 }?.let { Line(it.toString(), Theme.letters.number, Theme.colors.inkFaint) } }
}

@Composable
private fun ArtistRow(artist: Artist) {
    val router = LocalRouter.current
    val model = LocalModel.current
    LibraryRow(
        { router.open(artist) }, { ArtistItems(artist) }, { Artwork(model.library.cover(artist), CoverDetail.Thumbnail, Modifier.size(48.dp), isCircle = true) },
        { Line(artist.name, Theme.letters.body, Theme.colors.ink) }, null, 60.dp,
    ) {
        val albums = artist.albumCount?.takeIf { it > 0 }
        if (albums != null) {
            val label = count(Res.plurals.albums, albums)
            Line(albums.toString(), Theme.letters.number, Theme.colors.inkFaint, Modifier.clearAndSetSemantics { contentDescription = label })
        }
    }
}

@Composable
private fun PlaylistRow(playlist: Playlist) {
    val router = LocalRouter.current
    val model = LocalModel.current
    LibraryRow(
        { router.open(playlist) }, { PlaylistItems(playlist) }, { Artwork(playlist.coverArt, CoverDetail.Thumbnail, Modifier.size(60.dp), 14.dp) },
        { Line(playlist.title(), Theme.letters.subheading, Theme.colors.ink) }, count(Res.plurals.songs, playlist.songCount ?: 0), 72.dp,
    ) { if (model.isDownloaded(playlist)) Icon(Icons.Downloaded, stringResource(Res.string.downloaded), Modifier.size(18.dp), Theme.colors.accent) }
}

@Composable
private fun Nothing(listing: Listing) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val nothing = stringResource(Res.string.nothing_downloaded)
    when {
        listing.filters == setOf(LibraryFilter.Downloaded) -> Placeholder(Icons.Download, nothing, stringResource(Res.string.nothing_downloaded_text))
        listing.filters.isNotEmpty() -> Placeholder(Icons.Search, stringResource(Res.string.nothing_matches)) { TextButton(stringResource(Res.string.clear_filters), onClick = router::clearFilters) }
        model.isOffline -> Placeholder(Icons.Download, nothing, stringResource(Res.string.nothing_downloaded_offline))
        model.isSyncing || !model.library.hasLoaded -> LoadingRow()
        else -> Placeholder(Icons.Note, stringResource(Res.string.library_empty), stringResource(Res.string.library_empty_text))
    }
}

// Finding the way in a long list

/** Stays on top once the large titles have scrolled away. */
@Composable
private fun BoxScope.ListingBar(listing: Listing, top: Dp) {
    val router = LocalRouter.current
    val scope = rememberCoroutineScope()
    val isVisible by remember { derivedStateOf { router.library.firstVisibleItemIndex >= HEADER - 1 } }
    AnimatedVisibility(isVisible, Modifier.align(Alignment.TopCenter), fadeIn(), fadeOut()) {
        val background = Theme.colors.background
        Row(
            Modifier.fillMaxWidth().background(Brush.verticalGradient(0f to background, 0.75f to background.copy(alpha = 0.96f), 1f to background.copy(alpha = 0f)))
                .padding(top = top, bottom = Space.standard).padding(horizontal = Space.screen).heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.weight(1f).heightIn(min = 44.dp).pressable(0.99f) { scope.launch { router.library.animateScrollToItem(0) } }, Alignment.CenterStart) {
                Line(stringResource(router.kind.title), Theme.letters.heading, Theme.colors.ink)
            }
            val order = LocalModel.current.libraryOrder
            if (order != null) OrderButton { stop(listing) ?: stringResource(order) }
        }
    }
}

@Composable
private fun stop(listing: Listing): String? {
    val list = LocalRouter.current.library
    val title by remember(listing) {
        derivedStateOf { listing.stops.getOrNull(listing.stopAt(list.firstVisibleItemIndex))?.title }
    }
    return title?.text()
}

/** All albums of one of the rows made from the play history. */
@Composable
fun ShelfPage(page: Page.OfShelf, bottom: Dp) {
    val model = LocalModel.current
    val isCompact = LocalCompact.current
    val size = model.preferences.coverSize.takeIf { it.showsNames } ?: CoverSize.Medium
    PageFrame(page, stringResource(page.row.title), bottom) { width ->
        val columns = size.columns(width - Space.screen * 2, isCompact)
        item {
            Line(stringResource(page.row.title), Theme.letters.display, Theme.colors.ink, Modifier.padding(horizontal = Space.screen, vertical = Space.standard).semantics { heading() })
        }
        items(model.albums(page.row).chunked(columns)) { CoversLine(it, columns, size) }
    }
}
