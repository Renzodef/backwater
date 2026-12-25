package app.backwater.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import app.backwater.core.Album
import app.backwater.core.Artist
import app.backwater.core.Playlist
import app.backwater.core.Song
import app.backwater.app.DownloadState
import app.backwater.app.Favorites
import app.backwater.design.Eyebrow
import app.backwater.design.Hairline
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.Radius
import app.backwater.design.Space
import app.backwater.design.Theme
import app.backwater.design.pressable
import app.backwater.resources.*
import org.jetbrains.compose.resources.stringResource

/** Whether a menu is open, and where. */
@Stable
class MenuState {
    var isOpen by mutableStateOf(false)
        private set
    var place by mutableStateOf<Offset?>(null)
        private set

    fun open(at: Offset? = null) {
        place = at
        isOpen = true
    }

    fun close() {
        isOpen = false
    }
}

@Composable
fun rememberMenu() = remember { MenuState() }

class MenuScope(val close: () -> Unit)

/** Something with a menu. The menu opens below it, or where the pointer is. */
@Composable
fun WithMenu(state: MenuState, menu: @Composable MenuScope.() -> Unit, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val density = LocalDensity.current
    Box(modifier) {
        content()
        val colors = Theme.colors
        val place = state.place
        // The invisible point below which the menu opens.
        Box(if (place == null) Modifier.matchParentSize() else with(density) { Modifier.padding(start = place.x.toDp(), top = place.y.toDp()).size(1.dp) }) {
            DropdownMenu(
                state.isOpen, state::close, Modifier.widthIn(min = 220.dp, max = 320.dp), offset = DpOffset(0.dp, Space.tight),
                shape = RoundedCornerShape(Radius.card), containerColor = if (colors.isDark) app.backwater.design.Colors.dark.raised else colors.surface, tonalElevation = 0.dp,
            ) {
                Column(Modifier.padding(vertical = Space.tight)) { MenuScope(state::close).menu() }
            }
        }
    }
}

/** The other button of a mouse opens the menu. A finger does it by staying. */
fun Modifier.opensMenu(state: MenuState): Modifier = pointerInput(state) {
    awaitEachGesture {
        val event = awaitPointerEvent(PointerEventPass.Initial)
        if (event.type == PointerEventType.Press && event.buttons.isSecondaryPressed) {
            event.changes.forEach { it.consume() }
            state.open(event.changes.first().position)
        }
    }
}

@Composable
fun MenuScope.MenuItem(
    text: String, icon: ImageVector? = null, isOn: Boolean? = null, isDangerous: Boolean = false, isEnabled: Boolean = true, staysOpen: Boolean = false, onClick: () -> Unit,
) {
    val colors = Theme.colors
    val color = if (isDangerous) colors.warning else colors.ink
    Row(
        Modifier.fillMaxWidth().defaultMinSize(minHeight = 44.dp).alpha(if (isEnabled) 1f else 0.4f).pressable(0.99f, isEnabled) {
            if (!staysOpen) close()
            onClick()
        }.padding(horizontal = Space.standard),
        Arrangement.spacedBy(Space.medium), Alignment.CenterVertically,
    ) {
        if (icon != null) Icon(icon, null, Modifier.size(20.dp), if (isDangerous) color else colors.inkSoft)
        Line(text, Theme.letters.body, color, Modifier.weight(1f))
        if (isOn != null) if (isOn) Icon(Icons.Check, null, Modifier.size(18.dp), colors.accent) else Spacer(Modifier.width(18.dp))
    }
}

@Composable
fun MenuSeparator() = Hairline(Modifier.padding(vertical = Space.tight))

@Composable
fun MenuTitle(text: String) = Eyebrow(text, Modifier.padding(start = Space.standard, end = Space.standard, top = Space.medium, bottom = Space.tight))

/** Shows more choices in place. */
@Composable
fun MenuScope.MoreItems(text: String, icon: ImageVector, items: @Composable ColumnScope.() -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().defaultMinSize(minHeight = 44.dp).pressable(0.99f) { isOpen = !isOpen }.padding(horizontal = Space.standard),
        Arrangement.spacedBy(Space.medium), Alignment.CenterVertically,
    ) {
        Icon(icon, null, Modifier.size(20.dp), Theme.colors.inkSoft)
        Line(text, Theme.letters.body, Theme.colors.ink, Modifier.weight(1f))
        Icon(Icons.ChevronDown, null, Modifier.size(16.dp).rotate(if (isOpen) 180f else 0f), Theme.colors.inkSoft)
    }
    AnimatedVisibility(isOpen) { Column(Modifier.background(Theme.colors.hairline.copy(alpha = 0.05f)), content = items) }
}

// What can be done with things of the library

@Composable
private fun MenuScope.QueueItems(songs: suspend () -> List<Song>) {
    val model = LocalModel.current
    MenuItem(stringResource(Res.string.play_next), Icons.PlayNext) { model.with { model.enqueue(songs(), atEnd = false) } }
    MenuItem(stringResource(Res.string.play_last), Icons.PlayLast) { model.with { model.enqueue(songs(), atEnd = true) } }
}

@Composable
private fun MenuScope.AddToPlaylistItem(songs: suspend () -> List<Song>) {
    val model = LocalModel.current
    val router = LocalRouter.current
    MenuItem(stringResource(Res.string.add_to_playlist), Icons.AddTo, isEnabled = !model.isOffline) { model.with { router.question = Question.AddTo(songs()) } }
}

@Composable
fun MenuScope.SongItems(song: Song, onAlbumPage: Boolean = false) {
    val model = LocalModel.current
    val router = LocalRouter.current
    QueueItems { listOf(song) }
    MenuSeparator()
    val isStarred = song.id in model.library.starredIds
    MenuItem(stringResource(if (isStarred) Res.string.remove_from_favorites else Res.string.add_to_favorites), if (isStarred) Icons.HeartFilled else Icons.Heart) { model.library.toggleStar(song) }
    AddToPlaylistItem { listOf(song) }
    when (model.downloads.state(song.id)) {
        DownloadState.Done -> MenuItem(stringResource(Res.string.remove_download), Icons.Downloaded) { model.downloads.remove(listOf(song.id)) }
        DownloadState.None, DownloadState.Failed -> MenuItem(stringResource(Res.string.download), Icons.Download, isEnabled = !model.isOffline) { model.download(listOf(song)) }
        else -> MenuItem(stringResource(Res.string.cancel_download), Icons.Close) { model.downloads.remove(listOf(song.id)) }
    }
    if ((song.albumId != null && !onAlbumPage) || song.artistId != null) MenuSeparator()
    if (song.albumId != null && !onAlbumPage) MenuItem(stringResource(Res.string.go_to_album), Icons.Album) { router.openAlbum(song) }
    if (song.artistId != null) MenuItem(stringResource(Res.string.go_to_artist), Icons.Artist) { router.openArtist(song) }
}

@Composable
fun MenuScope.AlbumItems(album: Album, onAlbumPage: Boolean = false) {
    val model = LocalModel.current
    val router = LocalRouter.current
    if (!onAlbumPage) {
        MenuItem(stringResource(Res.string.play), Icons.Play) { model.play(album) }
        MenuItem(stringResource(Res.string.shuffle), Icons.Shuffle) { model.play(album, shuffled = true) }
    }
    QueueItems { model.songs(album) }
    MenuSeparator()
    AddToPlaylistItem { model.songs(album) }
    if (model.downloads.isDownloaded(album)) MenuItem(stringResource(Res.string.remove_download), Icons.Downloaded) { model.downloads.remove(album) }
    else MenuItem(stringResource(Res.string.download), Icons.Download, isEnabled = !model.isOffline) { model.download(album) }
    val artist = album.artistId
    if (artist != null) {
        MenuSeparator()
        MenuItem(stringResource(Res.string.go_to_artist), Icons.Artist) { router.open(Artist(artist, album.artist.orEmpty())) }
    }
}

@Composable
fun MenuScope.ArtistItems(artist: Artist) {
    val model = LocalModel.current
    MenuItem(stringResource(Res.string.play), Icons.Play) { model.play(artist) }
    MenuItem(stringResource(Res.string.shuffle), Icons.Shuffle) { model.play(artist, shuffled = true) }
    QueueItems { model.songs(artist) }
}

@Composable
fun MenuScope.PlaylistItems(playlist: Playlist) {
    val model = LocalModel.current
    val router = LocalRouter.current
    MenuItem(stringResource(Res.string.play), Icons.Play) { model.play(playlist) }
    MenuItem(stringResource(Res.string.shuffle), Icons.Shuffle) { model.play(playlist, shuffled = true) }
    QueueItems { model.songs(playlist) }
    if (model.isOffline || playlist.id == Favorites.ID) return
    MenuSeparator()
    if (model.isDownloaded(playlist)) MenuItem(stringResource(Res.string.remove_download), Icons.Downloaded) { model.removeDownload(playlist) }
    else MenuItem(stringResource(Res.string.download), Icons.Download) { model.download(playlist) }
    MenuSeparator()
    MenuItem(stringResource(Res.string.rename), Icons.Pencil) { router.question = Question.Rename(playlist) }
    MenuItem(stringResource(Res.string.delete), Icons.Trash, isDangerous = true) { router.question = Question.Delete(playlist) }
}

