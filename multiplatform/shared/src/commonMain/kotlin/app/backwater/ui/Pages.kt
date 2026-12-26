package app.backwater.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.backwater.app.AlbumStars
import app.backwater.app.AppModel
import app.backwater.app.CoverDetail
import app.backwater.app.CoverSize
import app.backwater.app.DownloadState
import app.backwater.app.Favorites
import app.backwater.app.Preferences
import app.backwater.core.Album
import app.backwater.core.AlbumDetail
import app.backwater.core.AlbumSortKey
import app.backwater.core.Artist
import app.backwater.core.Formatting
import app.backwater.core.LibrarySort
import app.backwater.core.PopularSongs
import app.backwater.core.Song
import app.backwater.core.SongSortKey
import app.backwater.core.SortChoice
import app.backwater.core.SubsonicError
import app.backwater.design.CapsuleButton
import app.backwater.design.Eyebrow
import app.backwater.design.Hairline
import app.backwater.design.IconButton
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.LoadingRow
import app.backwater.design.Placeholder
import app.backwater.design.PlayingBars
import app.backwater.design.ProgressRing
import app.backwater.design.Radius
import app.backwater.design.Space
import app.backwater.design.Spinner
import app.backwater.design.TextButton
import app.backwater.design.Theme
import app.backwater.design.pressable
import app.backwater.design.softShadow
import app.backwater.resources.*
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.jetbrains.compose.resources.stringResource

/** A page above the library: the way back, a name that appears when the title has scrolled away, and the colors of its cover. */
@Composable
fun PageFrame(page: Page, title: String, bottom: Dp, cover: String? = null, hasBack: Boolean = true, content: LazyListScope.(width: Dp) -> Unit) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val router = LocalRouter.current
    val top = WindowInsets.safeDrawing.asPaddingValues().calculateTopPadding()
    val width = maxWidth
    val list = page.list
    if (cover != null) Tint(cover) { if (list.firstVisibleItemIndex == 0) list.firstVisibleItemScrollOffset.toFloat() else null }
    LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(top = top + if (hasBack) 52.dp else Space.small, bottom = bottom + Space.large)) {
        content(width)
    }
    EndButton(list, bottom)
    val isDeep by remember(list) { derivedStateOf { list.firstVisibleItemIndex > 0 } }
    val background = Theme.colors.background
    // Keeps the title, or at least the clock of a phone, readable over the rows that pass under it.
    AnimatedVisibility(isDeep && (hasBack || top > 0.dp), enter = fadeIn(), exit = fadeOut()) {
        Box(Modifier.fillMaxWidth().height(top + if (hasBack) 72.dp else Space.standard).background(Brush.verticalGradient(0f to background, 0.72f to background.copy(alpha = 0.96f), 1f to background.copy(alpha = 0f))))
    }
    if (hasBack) {
        Row(Modifier.fillMaxWidth().padding(top = top + Space.tight, start = Space.small, end = Space.screen).height(44.dp), Arrangement.spacedBy(Space.tight), Alignment.CenterVertically) {
            IconButton(Icons.ChevronLeft, stringResource(Res.string.back), color = Theme.colors.ink) { router.back() }
            AnimatedVisibility(isDeep, enter = fadeIn(), exit = fadeOut()) { Line(title, Theme.letters.subheading, Theme.colors.ink) }
        }
    }
}

/** The colors of the cover behind the top of a page. They scroll away with it. */
@Composable
private fun Tint(cover: String, scroll: () -> Float?) {
    val colors = coverColors(cover)
    val strength by animateFloatAsState(if (colors == null) 0f else 1f, tween(500))
    if (colors == null) return
    val first = colors.quarters[0]
    val second = colors.quarters[1]
    Box(
        Modifier.fillMaxWidth().height(400.dp).graphicsLayer {
            val offset = scroll()
            alpha = if (offset == null) 0f else strength
            translationY = -(offset ?: 0f)
        }.background(Brush.verticalGradient(0f to first.copy(alpha = 0.32f), 0.4f to second.copy(alpha = 0.16f), 1f to Color.Transparent)),
    )
}

// Songs

/** One song. With a [number] it stands on its album, without one it shows its cover. */
@Composable
fun SongRow(
    song: Song, onClick: () -> Unit, modifier: Modifier = Modifier, number: Int? = null, showsArtist: Boolean = true, onAlbumPage: Boolean = false, isPopular: Boolean = false,
    extra: (@Composable MenuScope.() -> Unit)? = null, end: (@Composable () -> Unit)? = null,
) {
    val model = LocalModel.current
    val player = model.player
    val colors = Theme.colors
    val menu = rememberMenu()
    val isCurrent = player.currentSong?.id == song.id
    val isPlayable = model.isPlayable(song)
    WithMenu(menu, {
        SongItems(song, onAlbumPage)
        if (extra != null) {
            MenuSeparator()
            extra()
        }
    }, modifier.fillMaxWidth()) {
        Column(Modifier.opensMenu(menu).pressable(0.99f, onLongClick = { menu.open() }, onClick = onClick).padding(start = Space.screen)) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 52.dp).graphicsLayer { alpha = if (isPlayable) 1f else 0.4f }.padding(vertical = if (number == null) 6.dp else 0.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (number != null) {
                    Box(Modifier.width(30.dp), Alignment.CenterStart) {
                        // In the margin, so that the numbers stay in line.
                        androidx.compose.animation.AnimatedVisibility(isPopular, Modifier.offset(x = (-13).dp), enter = fadeIn(), exit = fadeOut()) {
                            Icon(Icons.StarFilled, stringResource(Res.string.popular), Modifier.size(12.dp), colors.accent)
                        }
                        if (isCurrent) PlayingBars(player.isPlaying, colors.accent, Modifier.size(15.dp)) else Line(number.toString(), Theme.letters.number, colors.inkFaint)
                    }
                } else {
                    Box(contentAlignment = Alignment.Center) {
                        Artwork(song.coverArt, CoverDetail.Thumbnail, Modifier.size(46.dp), 4.dp)
                        if (isCurrent) Box(Modifier.size(46.dp).background(Color.Black.copy(alpha = 0.5f), RoundedCornerShape(4.dp)), Alignment.Center) { PlayingBars(player.isPlaying, app.backwater.design.Colors.dark.accent) }
                    }
                    Spacer(Modifier.width(Space.medium))
                }
                Column(Modifier.weight(1f)) {
                    Line(song.title, Theme.letters.body, if (isCurrent) colors.accent else colors.ink)
                    if (showsArtist && !song.artist.isNullOrEmpty()) Line(song.artist, Theme.letters.detail, colors.inkSoft)
                }
                Spacer(Modifier.width(Space.small))
                DownloadBadge(model.downloads.state(song.id))
                song.duration?.let { Line(Formatting.duration(it), Theme.letters.number, colors.inkSoft) }
                if (end != null) end() else IconButton(Icons.More, stringResource(Res.string.more), iconSize = 20.dp) { menu.open() }
                Spacer(Modifier.width(Space.small))
            }
            Hairline(Modifier.padding(start = if (number == null) 58.dp else 30.dp, end = Space.screen))
        }
    }
}

@Composable
private fun DownloadBadge(state: DownloadState) = when (state) {
    DownloadState.None -> Unit
    DownloadState.Done -> Icon(Icons.Downloaded, stringResource(Res.string.downloaded), Modifier.padding(end = Space.small).size(15.dp), Theme.colors.inkFaint)
    DownloadState.Failed -> Icon(Icons.Warning, stringResource(Res.string.download_failed), Modifier.padding(end = Space.small).size(16.dp), Theme.colors.warning)
    DownloadState.Waiting -> ProgressRing(0f, Modifier.padding(end = Space.small), 14.dp)
    is DownloadState.Loading -> ProgressRing(state.progress, Modifier.padding(end = Space.small), 14.dp)
}

/** Play and shuffle, and whatever stands beside them. */
@Composable
private fun PlayButtons(isEnabled: Boolean, onPlay: (shuffled: Boolean) -> Unit, modifier: Modifier = Modifier, end: @Composable () -> Unit = {}) =
    Row(modifier.widthIn(max = 520.dp).fillMaxWidth(), Arrangement.spacedBy(Space.medium), Alignment.CenterVertically) {
        CapsuleButton(stringResource(Res.string.play), Modifier.weight(1f), Icons.Play, isFilled = true, isEnabled = isEnabled) { onPlay(false) }
        CapsuleButton(stringResource(Res.string.shuffle), Modifier.weight(1f), Icons.Shuffle, isEnabled = isEnabled) { onPlay(true) }
        end()
    }

@Composable
private fun DownloadButton(songs: List<Song>, isDone: Boolean, onRemove: () -> Unit, onDownload: () -> Unit) {
    val model = LocalModel.current
    val progress = model.downloads.progress(songs)
    val cancel = stringResource(Res.string.cancel_download)
    when {
        progress != null -> Box(Modifier.size(44.dp).pressable(0.9f, label = cancel, onClick = onRemove), Alignment.Center) { ProgressRing(progress) }
        isDone -> IconButton(Icons.Downloaded, stringResource(Res.string.remove_download), color = Theme.colors.accent, onClick = onRemove)
        else -> IconButton(Icons.Download, stringResource(Res.string.download), isEnabled = !model.isOffline && songs.isNotEmpty(), onClick = onDownload)
    }
}

@Composable
private fun PageTitle(text: String, modifier: Modifier = Modifier, isLarge: Boolean = false, align: TextAlign? = null) =
    Text(text, modifier.semantics { heading() }, Theme.colors.ink, style = if (isLarge) Theme.letters.display else Theme.letters.title, maxLines = 4, overflow = TextOverflow.Ellipsis, textAlign = align)

@Composable
private fun SectionTitle(text: String) =
    Line(text, Theme.letters.heading, Theme.colors.ink, Modifier.padding(start = Space.screen, end = Space.screen, top = Space.section, bottom = Space.standard).semantics { heading() })

// Album

@Composable
fun AlbumPage(page: Page.OfAlbum, bottom: Dp) {
    val model = LocalModel.current
    val isCompact = LocalCompact.current
    LaunchedEffect(page, model.isOffline) {
        if (page.detail == null) page.detail = model.library.storedAlbum(page.album.id)
        try {
            page.detail = model.library.album(page.album.id)
        } catch (_: SubsonicError) {
            val local = model.downloads.index.albumSongs(page.album.id)
            if (page.detail == null && local.isNotEmpty()) page.detail = AlbumDetail(page.album, local)
        }
        page.hasFailed = page.detail == null
        val artist = (page.detail?.album ?: page.album).artistId
        if (artist == null || model.isOffline) return@LaunchedEffect
        try {
            page.related = newestFirst(model.library.artist(artist).albums.filter { it.id != page.album.id })
        } catch (_: SubsonicError) {
            // The page is complete without them.
        }
    }
    val detail = page.detail
    val album = detail?.album ?: page.album
    val songs = detail?.songs.orEmpty()
    // What to compare the songs by. Null while the stars are turned off.
    val showsStars = model.preferences.showsPopularSongs
    val comparison = remember(showsStars, album, songs) { if (showsStars) PopularSongs.comparison(songs, album) else null }
    LaunchedEffect(page, songs.map { it.id }, comparison, showsStars, model.isOffline, page.recalculations) { findStars(model, page, album, songs) }
    PageFrame(page, album.name, bottom, album.coverArt) { width ->
        item("header") { AlbumHeader(page, album, songs, comparison != null) }
        if (detail == null) {
            item("wait") {
                if (page.hasFailed) Placeholder(Icons.NoConnection, stringResource(Res.string.album_unavailable), stringResource(Res.string.connect_for_album)) else LoadingRow()
            }
        } else {
            val discs = detail.discs
            for (disc in discs) {
                if (discs.size > 1) item("disc.${disc.first().id}") {
                    Eyebrow(stringResource(Res.string.disc, disc.first().discNumber ?: 1), Modifier.padding(start = Space.screen, top = Space.large, bottom = Space.small))
                }
                itemsIndexed(disc, { index, song -> "$index.${song.id}" }) { index, song ->
                    SongRow(song, { model.play(songs, song) }, number = song.track ?: (index + 1), showsArtist = song.artist != album.artist, onAlbumPage = true, isPopular = song.id in page.popular)
                }
            }
        }
        if (page.related.isNotEmpty()) {
            item("more") { SectionTitle(stringResource(Res.string.more_by, album.artist.orEmpty())) }
            val columns = CoverSize.Medium.columns(width - Space.screen * 2, isCompact)
            items(page.related.chunked(columns)) { CoversLine(it, columns, CoverSize.Medium, showsArtist = false) }
        }
    }
}

private suspend fun findStars(model: AppModel, page: Page.OfAlbum, album: Album, songs: List<Song>) {
    if (songs.isEmpty()) return
    val isAsked = page.recalculations != page.answeredRecalculations
    page.answeredRecalculations = page.recalculations
    page.starSearch = if (isAsked) StarSearch.Running else StarSearch.Finished
    coroutineScope {
        // Answers that are kept here come at once, and need no announcement.
        val announcement = launch {
            delay(400)
            page.starSearch = StarSearch.Running
        }
        val found = model.popularSongs(songs, album, isAsked)
        announcement.cancel()
        page.starSearch = when (found) {
            is AlbumStars.Songs -> StarSearch.Finished.also { page.popular = found.ids }
            // The stars from before stay when there is no answer to compare them with.
            is AlbumStars.Missing -> StarSearch.Stopped(found.reason).also { if (found.reason != AlbumStars.Reason.Unanswered) page.popular = emptySet() }
            null -> StarSearch.Finished.also { page.popular = emptySet() }
        }
    }
}

/** That the stars are on their way, or why there are none. */
@Composable
private fun StarLine(page: Page.OfAlbum, align: Alignment) = AnimatedContent(page.starSearch, contentAlignment = align, transitionSpec = { fadeIn() togetherWith fadeOut() }) { search ->
    val text = when (search) {
        StarSearch.Finished -> return@AnimatedContent
        StarSearch.Running -> Res.string.finding_stars
        is StarSearch.Stopped -> if (page.popular.isNotEmpty()) Res.string.stars_not_updated else when (search.reason) {
            AlbumStars.Reason.Unrecognized -> Res.string.stars_unrecognized
            AlbumStars.Reason.TooFewPlays -> Res.string.stars_few_plays
            AlbumStars.Reason.Offline -> Res.string.stars_offline
            AlbumStars.Reason.Unanswered -> Res.string.stars_unanswered
        }
    }
    Row(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(Space.small), Alignment.CenterVertically) {
        if (search == StarSearch.Running) Spinner(size = 14.dp) else Icon(Icons.StarOff, null, Modifier.size(17.dp), Theme.colors.inkSoft)
        Line(stringResource(text), Theme.letters.footnote, Theme.colors.inkSoft, maxLines = 2)
    }
}

internal fun newestFirst(albums: List<Album>) = LibrarySort.albums(albums, SortChoice(AlbumSortKey.Year, false))

@Composable
private fun AlbumHeader(page: Page.OfAlbum, album: Album, songs: List<Song>, hasComparison: Boolean) {
    val model = LocalModel.current
    val isCompact = LocalCompact.current
    val align = if (isCompact) Alignment.CenterHorizontally else Alignment.Start
    val cover = @Composable { side: Dp ->
        val shape = RoundedCornerShape(Radius.hero)
        Artwork(album.coverArt, CoverDetail.Large, Modifier.width(side).softShadow(shape), Radius.hero)
    }
    val titles = @Composable {
        Column(verticalArrangement = Arrangement.spacedBy(Space.small), horizontalAlignment = align) {
            Eyebrow(stringResource(Res.string.album))
            PageTitle(album.name, isLarge = !isCompact, align = if (isCompact) TextAlign.Center else null)
            val artist = album.artistId
            val router = LocalRouter.current
            Box(Modifier.pressable(0.98f, isEnabled = artist != null) { artist?.let { router.open(Artist(it, album.artist.orEmpty())) } }) {
                Line(album.artist.orEmpty(), Theme.letters.body.copy(fontSize = Theme.letters.subheading.fontSize), Theme.colors.accent)
            }
            Line(metaLine(album.year, if (songs.isEmpty()) album.songCount ?: 0 else songs.size, if (songs.isEmpty()) album.duration ?: 0 else songs.sumOf { it.duration ?: 0 }), Theme.letters.footnote, Theme.colors.inkSoft)
            if (model.preferences.showsPopularSongs) StarLine(page, if (isCompact) Alignment.TopCenter else Alignment.TopStart)
        }
    }
    val actions = @Composable { modifier: Modifier ->
        Column(modifier, Arrangement.spacedBy(Space.small), Alignment.CenterHorizontally) {
            PlayButtons(songs.any(model::isPlayable), { model.play(songs, shuffled = it) })
            Row(horizontalArrangement = Arrangement.spacedBy(Space.large)) {
                DownloadButton(songs, model.downloads.isComplete(songs), { model.downloads.remove(album); model.downloads.remove(songs.map { it.id }) }) { model.download(album) }
                val menu = rememberMenu()
                WithMenu(menu, {
                    AlbumItems(album, onAlbumPage = true)
                    if (model.preferences.showsPopularSongs) {
                        MenuSeparator()
                        MenuItem(stringResource(Res.string.recalculate_stars), Icons.Star, isEnabled = hasComparison && !model.isOffline && page.starSearch != StarSearch.Running) { page.recalculations++ }
                    }
                }) { IconButton(Icons.More, stringResource(Res.string.more)) { menu.open() } }
            }
        }
    }
    if (isCompact) {
        Column(Modifier.fillMaxWidth().padding(horizontal = Space.screen).padding(bottom = Space.medium), Arrangement.spacedBy(Space.large), Alignment.CenterHorizontally) {
            cover(260.dp)
            titles()
            actions(Modifier)
        }
    } else {
        Row(Modifier.fillMaxWidth().padding(horizontal = Space.screen).padding(bottom = Space.large), Arrangement.spacedBy(Space.section), Alignment.CenterVertically) {
            cover(240.dp)
            Column(Modifier.weight(1f), Arrangement.spacedBy(Space.large)) {
                titles()
                actions(Modifier.widthIn(max = 380.dp))
            }
        }
    }
}

// Artist

@Composable
fun ArtistPage(page: Page.OfArtist, bottom: Dp) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val isCompact = LocalCompact.current
    val artist = page.artist
    LaunchedEffect(page, model.isOffline) {
        if (model.isOffline) {
            page.albums = newestFirst(model.downloads.lists.albums.filter { it.isBy(artist.id) })
            return@LaunchedEffect
        }
        if (page.albums == null) page.albums = model.library.storedArtist(artist.id)?.let { newestFirst(it.albums) }
        page.albums = newestFirst(
            try {
                model.library.artist(artist.id).albums
            } catch (_: SubsonicError) {
                model.visibleAlbums.filter { it.isBy(artist.id) }
            },
        )
        page.info = model.library.artistInfo(artist.id)
    }
    val albums = page.albums
    val cover = model.library.cover(artist) ?: albums?.firstOrNull()?.coverArt
    val similar = page.info?.similarArtists.orEmpty()
    val biography = remember(page.info) { page.info?.biography?.replace(Regex("<[^>]+>"), "")?.trim()?.takeIf { it.isNotEmpty() } }
    PageFrame(page, artist.name, bottom, cover) { width ->
        item("header") {
            Column(Modifier.fillMaxWidth().padding(horizontal = Space.screen), Arrangement.spacedBy(Space.large)) {
                Row(horizontalArrangement = Arrangement.spacedBy(Space.standard), verticalAlignment = Alignment.Bottom) {
                    Column(Modifier.weight(1f), Arrangement.spacedBy(Space.small)) {
                        Eyebrow(stringResource(Res.string.artist))
                        PageTitle(artist.name, isLarge = true)
                        if (!albums.isNullOrEmpty()) Line(count(Res.plurals.albums, albums.size), Theme.letters.footnote, Theme.colors.inkSoft)
                    }
                    Artwork(cover, CoverDetail.Medium, Modifier.width(if (isCompact) 104.dp else 148.dp).softShadow(CircleShape), isCircle = true)
                }
                PlayButtons(!albums.isNullOrEmpty(), { model.play(artist, shuffled = it) })
            }
        }
        if (albums == null) {
            item("wait") { LoadingRow() }
        } else if (albums.isEmpty()) {
            item("empty") { Placeholder(Icons.Album, stringResource(Res.string.no_albums), stringResource(if (model.isOffline) Res.string.nothing_downloaded_yet else Res.string.server_has_no_albums)) }
        } else {
            item("albums") { SectionTitle(stringResource(Res.string.albums)) }
            val size = if (isCompact) CoverSize.Large else CoverSize.Medium
            val columns = size.columns(width - Space.screen * 2, isCompact)
            items(albums.chunked(columns)) { CoversLine(it, columns, size, showsArtist = false) }
        }
        if (biography != null) {
            item("about") {
                Column {
                    SectionTitle(stringResource(Res.string.about))
                    Column(Modifier.padding(horizontal = Space.screen).widthIn(max = 640.dp)) {
                        Text(
                            biography, color = Theme.colors.inkSoft, style = Theme.letters.body.copy(fontFamily = Theme.letters.serif, lineHeight = Theme.letters.heading.lineHeight),
                            maxLines = if (page.isBiographyOpen) Int.MAX_VALUE else 5, overflow = TextOverflow.Ellipsis,
                        )
                        TextButton(stringResource(if (page.isBiographyOpen) Res.string.show_less else Res.string.read_more)) { page.isBiographyOpen = !page.isBiographyOpen }
                    }
                }
            }
        }
        if (similar.isNotEmpty() && !model.isOffline) {
            item("similar") {
                Column {
                    SectionTitle(stringResource(Res.string.similar_artists))
                    LazyRow(contentPadding = PaddingValues(horizontal = Space.screen), horizontalArrangement = Arrangement.spacedBy(Space.standard)) {
                        items(similar, { it.id }) { other ->
                            Column(Modifier.width(112.dp).pressable { router.open(other) }, horizontalAlignment = Alignment.CenterHorizontally) {
                                Artwork(model.library.cover(other), CoverDetail.Medium, Modifier.fillMaxWidth(), isCircle = true)
                                Line(other.name, Theme.letters.name, Theme.colors.ink, Modifier.padding(top = Space.small))
                            }
                        }
                    }
                }
            }
        }
    }
}

// Playlist

@Composable
fun PlaylistPage(page: Page.OfPlaylist, bottom: Dp) {
    val model = LocalModel.current
    val playlist = page.playlist
    val isFavorites = playlist.id == Favorites.ID
    val order = model.preferences.songOrder(playlist.id)
    suspend fun load() {
        try {
            val detail = model.library.playlist(playlist.id)
            if (detail.songs != page.entries?.map { it.song }) page.entries = detail.songs.map { Entry(it) }
            page.name = detail.playlist.name
            page.hasFailed = false
        } catch (_: SubsonicError) {
            page.hasFailed = page.entries == null
        }
    }
    LaunchedEffect(page, model.isOffline, model.library.playlists) {
        if (isFavorites) return@LaunchedEffect
        if (page.entries == null) page.entries = model.library.storedPlaylist(playlist.id)?.songs?.map { Entry(it) }
        load()
    }
    val entries = if (isFavorites) remember(model.library.starred) { model.library.starred.map { Entry(it, it.id) } } else page.entries
    val shown = remember(entries, order) { LibrarySort.songs(entries.orEmpty(), order) { it.song } }
    val songs = remember(shown) { shown.map { it.song } }
    val title = if (isFavorites) stringResource(Res.string.favorites) else page.name
    val canChange = !isFavorites && !model.isOffline
    val reorder = rememberReorder(page.list, shown.map { it.id }, { from, to ->
        page.entries = page.entries?.toMutableList()?.apply { add(to, removeAt(from)) }
    }) {
        val moved = page.entries.orEmpty().map { it.song }
        model.with { if (!model.library.reorder(playlist, moved)) load() }
    }
    PageFrame(page, title, bottom, playlist.coverArt.takeIf { !isFavorites }) {
        item("header") { PlaylistHeader(page, title, songs, order, canChange) }
        if (entries == null) {
            item("wait") {
                if (page.hasFailed) Placeholder(Icons.NoConnection, stringResource(Res.string.playlist_unavailable), stringResource(Res.string.connect_for_playlist)) else LoadingRow()
            }
        } else if (entries.isEmpty()) {
            item("empty") {
                if (isFavorites) Placeholder(Icons.Heart, stringResource(Res.string.no_favorites), stringResource(Res.string.no_favorites_text))
                else Placeholder(Icons.Queue, stringResource(Res.string.no_songs), stringResource(Res.string.no_songs_text))
            }
        }
        items(shown, { it.id }) { entry ->
            SongRow(
                entry.song, { if (!page.isMoving) model.play(songs, entry.song) }, movable(reorder, entry.id),
                extra = if (!canChange) null else ({
                    MenuItem(stringResource(Res.string.remove_from_playlist), Icons.Trash, isDangerous = true) {
                        val index = page.entries?.indexOfFirst { it.id == entry.id } ?: -1
                        if (index >= 0) {
                            page.entries = page.entries?.filter { it.id != entry.id }
                            model.with { if (!model.library.removeSongs(listOf(index), playlist)) load() }
                        }
                    }
                }),
                end = if (!page.isMoving) null else ({ Handle(reorder, entry.id, stringResource(Res.string.move_songs)) }),
            )
        }
    }
}

@Composable
private fun PlaylistHeader(page: Page.OfPlaylist, title: String, songs: List<Song>, order: SortChoice<SongSortKey>, canChange: Boolean) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val playlist = page.playlist
    val isFavorites = playlist.id == Favorites.ID
    Column(Modifier.fillMaxWidth().padding(horizontal = Space.screen).padding(bottom = Space.small)) {
        Row(horizontalArrangement = Arrangement.spacedBy(Space.standard), verticalAlignment = Alignment.Bottom) {
            Artwork(playlist.coverArt, CoverDetail.Medium, Modifier.width(if (LocalCompact.current) 120.dp else 180.dp).softShadow(RoundedCornerShape(Radius.hero)), Radius.hero)
            Column(Modifier.weight(1f), Arrangement.spacedBy(Space.small)) {
                Eyebrow(stringResource(Res.string.playlist))
                PageTitle(title)
                Line(metaLine(null, if (songs.isEmpty()) playlist.songCount ?: 0 else songs.size, if (songs.isEmpty()) playlist.duration ?: 0 else songs.sumOf { it.duration ?: 0 }), Theme.letters.footnote, Theme.colors.inkSoft)
            }
        }
        PlayButtons(songs.any(model::isPlayable), { model.play(songs, shuffled = it) }, Modifier.padding(top = Space.large)) {
            DownloadButton(songs, model.isDownloaded(playlist) && model.downloads.isComplete(songs), { model.removeDownload(playlist) }) {
                if (isFavorites) router.question = Question.DownloadFavorites else model.download(playlist)
            }
        }
        if (songs.size > 1) {
            Spacer(Modifier.height(Space.medium))
            if (page.isMoving) {
                OrderLine(Icons.Check, stringResource(Res.string.done), Theme.colors.accent) { page.isMoving = false }
            } else {
                val menu = rememberMenu()
                WithMenu(menu, {
                    val keys = SongSortKey.entries.filter { it != if (isFavorites) SongSortKey.Playlist else SongSortKey.DateAdded }
                    SortItems(keys, order, { stringResource(it.title) }, SongSortKey::startsAscending) { choice -> model.change { it.withSongOrder(playlist.id, choice) } }
                    if (canChange) {
                        MenuSeparator()
                        MenuItem(stringResource(Res.string.move_songs), Icons.Grip) {
                            model.change { it.withSongOrder(playlist.id, Preferences.ownOrder(playlist.id)) }
                            page.isMoving = true
                        }
                    }
                }) { OrderLine(Icons.Sort, stringResource(order.text), Theme.colors.inkSoft) { menu.open() } }
            }
        }
    }
}

@Composable
private fun OrderLine(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, color: Color, onClick: () -> Unit) =
    Row(Modifier.heightIn(min = 44.dp).pressable(onClick = onClick), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(16.dp), color)
        Line(text, Theme.letters.detail, color)
    }
