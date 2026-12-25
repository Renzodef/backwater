package app.backwater.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.backwater.app.CoverDetail
import app.backwater.app.QueueElsewhere
import app.backwater.core.Formatting
import app.backwater.core.Song
import app.backwater.design.Chip
import app.backwater.design.Hairline
import app.backwater.design.IconButton
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.Radius
import app.backwater.design.Space
import app.backwater.design.Spinner
import app.backwater.design.Theme
import app.backwater.design.chrome
import app.backwater.design.pressable
import app.backwater.player.Player
import app.backwater.resources.*
import org.jetbrains.compose.resources.stringResource

/** The player and the search field in one card, on every page. */
@Composable
fun Dock(modifier: Modifier = Modifier) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val isCompact = LocalCompact.current
    val isTyping = router.isSearchFocused
    // On a phone the keyboard needs the room.
    val isTight = isTyping && isCompact
    val offer = if (isTight) null else model.queueElsewhere
    val song = if (isTight || offer != null) null else model.player.currentSong
    Column(modifier.testTag("dock").widthIn(max = 880.dp).padding(horizontal = Space.medium)) {
        AnimatedVisibility(isTyping, enter = fadeIn(), exit = fadeOut()) { FilterStrip() }
        Column(Modifier.fillMaxWidth().chrome(RoundedCornerShape(Radius.dock))) {
            AnimatedVisibility(offer != null, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) { Last(offer) { ContinueRow(it) } }
            AnimatedVisibility(song != null, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
                Last(song) {
                    if (isCompact) MiniPlayer(it) else {
                        Column {
                            PlayerBar(it)
                            Hairline(Modifier.padding(horizontal = Space.screen))
                        }
                    }
                }
            }
            SearchField()
        }
    }
}

/** Keeps showing the last value while its place closes. */
@Composable
private fun <Value : Any> Last(value: Value?, content: @Composable (Value) -> Unit) {
    var last by remember { mutableStateOf(value) }
    if (value != null) last = value
    last?.let { content(it) }
}

@Composable
fun PlayButton(player: Player, size: Dp = 44.dp, iconSize: Dp = 24.dp) {
    if (player.isWaiting) {
        Box(Modifier.size(size), Alignment.Center) { Spinner(Theme.colors.ink) }
    } else {
        IconButton(
            if (player.isPlaying) Icons.Pause else Icons.Play, stringResource(if (player.isPlaying) Res.string.pause else Res.string.play),
            size = size, iconSize = iconSize, color = Theme.colors.ink, onClick = player::toggle,
        )
    }
}

@Composable
private fun SongButton(song: Song, side: Dp, modifier: Modifier = Modifier) {
    val router = LocalRouter.current
    Row(modifier.pressable(0.98f, label = stringResource(Res.string.opens_player)) { router.openPlayer() }, Arrangement.spacedBy(Space.medium), Alignment.CenterVertically) {
        Artwork(song.coverArt, CoverDetail.Thumbnail, Modifier.size(side), 5.dp)
        Column(Modifier.weight(1f)) {
            Line(song.title, Theme.letters.name, Theme.colors.ink)
            Line(song.artist.orEmpty(), Theme.letters.footnote, Theme.colors.inkSoft)
        }
    }
}

@Composable
private fun MiniPlayer(song: Song) {
    val player = LocalModel.current.player
    Column {
        Row(Modifier.padding(start = 10.dp, end = Space.tight, top = Space.small, bottom = Space.small), verticalAlignment = Alignment.CenterVertically) {
            SongButton(song, 40.dp, Modifier.weight(1f))
            PlayButton(player)
            IconButton(Icons.Next, stringResource(Res.string.next), color = Theme.colors.ink, onClick = player::next)
        }
        val colors = Theme.colors
        Canvas(Modifier.fillMaxWidth().padding(horizontal = Space.standard).height(2.dp)) {
            val round = CornerRadius(size.height / 2)
            drawRoundRect(colors.hairline, cornerRadius = round)
            drawRoundRect(colors.accent, size = Size(size.width * player.progress.toFloat(), size.height), cornerRadius = round)
        }
    }
}

@Composable
private fun PlayerBar(song: Song) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val player = model.player
    Row(Modifier.padding(horizontal = Space.screen, vertical = Space.small), Arrangement.spacedBy(Space.large), Alignment.CenterVertically) {
        SongButton(song, 48.dp, Modifier.weight(1f))
        Column(Modifier.widthIn(max = 420.dp).weight(1.3f), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(horizontalArrangement = Arrangement.spacedBy(Space.small), verticalAlignment = Alignment.CenterVertically) {
                IconButton(Icons.Previous, stringResource(Res.string.previous), size = 40.dp, color = Theme.colors.ink, onClick = player::previous)
                PlayButton(player)
                IconButton(Icons.Next, stringResource(Res.string.next), size = 40.dp, color = Theme.colors.ink, onClick = player::next)
            }
            Scrubber(player, showsTimes = false)
        }
        Row(Modifier.weight(1f), Arrangement.End, Alignment.CenterVertically) {
            HeartButton(song, 40.dp)
            IconButton(Icons.Lyrics, stringResource(Res.string.lyrics), size = 40.dp) { router.openPlayer(PlayerPanel.Lyrics) }
            IconButton(Icons.Queue, stringResource(Res.string.queue), size = 40.dp) { router.openPlayer(PlayerPanel.Queue) }
        }
    }
}

@Composable
fun HeartButton(song: Song, size: Dp = 44.dp) {
    val library = LocalModel.current.library
    val hasHeart = song.id in library.starredIds
    IconButton(
        if (hasHeart) Icons.HeartFilled else Icons.Heart, stringResource(if (hasHeart) Res.string.remove_from_favorites else Res.string.add_to_favorites),
        size = size, color = if (hasHeart) Theme.colors.accent else Theme.colors.inkSoft,
    ) { library.toggleStar(song) }
}

/** The line that shows how far the song is. It can be pulled or tapped. */
@Composable
fun Scrubber(player: Player, showsTimes: Boolean = true) {
    val colors = Theme.colors
    var pulled by remember { mutableStateOf<Float?>(null) }
    val duration by rememberUpdatedState(player.duration)
    val label = stringResource(Res.string.position)
    Column {
        Canvas(
            Modifier.fillMaxWidth().height(if (showsTimes) 28.dp else 16.dp).semantics {
                contentDescription = label
                progressBarRangeInfo = ProgressBarRangeInfo(player.progress.toFloat(), 0f..1f)
                setProgress { value -> player.seek(value * player.duration); true }
            }.pointerInput(player) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    fun part(x: Float) = (x / size.width).coerceIn(0f, 1f)
                    pulled = part(down.position.x)
                    down.consume()
                    var isDone = false
                    while (!isDone) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        pulled = part(change.position.x)
                        isDone = change.changedToUp()
                        change.consume()
                    }
                    pulled?.takeIf { isDone && duration > 0 }?.let { player.seek(it * duration) }
                    pulled = null
                }
            },
        ) {
            val part = pulled ?: player.progress.toFloat()
            val height = (if (pulled == null) 3.dp else 7.dp).toPx()
            val top = (size.height - height) / 2
            val round = CornerRadius(height / 2)
            drawRoundRect(colors.ink.copy(alpha = 0.18f), Offset(0f, top), Size(size.width, height), round)
            drawRoundRect(colors.ink, Offset(0f, top), Size(size.width * part, height), round)
        }
        if (showsTimes) {
            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
                val position = pulled?.let { it * player.duration } ?: player.position
                val style = Theme.letters.caption.copy(fontFeatureSettings = "tnum")
                Line(Formatting.duration(position), style, colors.inkFaint)
                Line("−" + Formatting.duration((player.duration - position).coerceAtLeast(0.0)), style, colors.inkFaint)
            }
        }
    }
}

/** Stands in for the small player when the last music played on another device. */
@Composable
private fun ContinueRow(offer: QueueElsewhere) {
    val model = LocalModel.current
    Row(Modifier.padding(start = 14.dp, end = Space.tight, top = Space.small, bottom = Space.small), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).pressable(0.98f, onClick = model::continueFromElsewhere), Arrangement.spacedBy(Space.medium), Alignment.CenterVertically) {
            Artwork(offer.song.coverArt, CoverDetail.Thumbnail, Modifier.size(40.dp), 5.dp)
            Column {
                Row(horizontalArrangement = Arrangement.spacedBy(Space.tight), verticalAlignment = Alignment.CenterVertically) {
                    val isPhone = offer.place.contains("phone", ignoreCase = true) || offer.place.contains("android", ignoreCase = true)
                    Icon(if (isPhone) Icons.Device else Icons.Computer, null, Modifier.size(14.dp), Theme.colors.accent)
                    Line(stringResource(Res.string.continue_from, offer.place), Theme.letters.footnote.copy(fontWeight = Theme.letters.name.fontWeight), Theme.colors.accent)
                }
                Line(listOfNotNull(offer.song.title, offer.song.artist).joinToString(" · "), Theme.letters.detail, Theme.colors.ink)
            }
        }
        IconButton(Icons.Close, stringResource(Res.string.not_now), iconSize = 18.dp, onClick = model::dismissQueueElsewhere)
    }
}

/** The field under the thumb. It is always there, on every page. */
@Composable
private fun SearchField() {
    val router = LocalRouter.current
    val focus = remember { FocusRequester() }
    val manager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    // What was asked before this field was there, such as before a phone was turned, is over.
    val answered = remember { router.focusRequests }
    LaunchedEffect(router.focusRequests) {
        if (router.focusRequests == answered) return@LaunchedEffect
        focus.requestFocus()
        // Someone may have put it away while the cursor stayed in the field.
        keyboard?.show()
    }
    LaunchedEffect(router.blurRequests) { if (router.blurRequests > 0 && router.isSearchFocused) manager.clearFocus() }
    val prompt = stringResource(Res.string.search_your_music)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp).pointerInput(Unit) {
            // The whole strip opens the field, not only its text.
            awaitEachGesture {
                awaitFirstDown()
                val up = awaitPointerEvent().changes.firstOrNull()
                if (up != null && up.changedToUp()) focus.requestFocus()
            }
        }.padding(start = 18.dp, end = 6.dp),
        Arrangement.spacedBy(Space.small), Alignment.CenterVertically,
    ) {
        Icon(Icons.Search, null, Modifier.size(20.dp), Theme.colors.inkSoft)
        TextBox(
            router.query, router::search, Modifier.weight(1f).focusRequester(focus), prompt, action = ImeAction.Search,
            onFocus = { router.isSearchFocused = it }, onAction = { manager.clearFocus() },
        )
        if (router.isSearching) {
            IconButton(Icons.Close, stringResource(if (router.canClearSearch) Res.string.clear else Res.string.close_search), iconSize = 18.dp, onClick = router::clearOrCloseSearch)
        }
    }
}

/** Ways to narrow the library, right above the field while someone types. */
@Composable
private fun FilterStrip() {
    val router = LocalRouter.current
    val filters = router.listing?.second?.suggestions.orEmpty().let { list -> (router.filters + list).distinct().sortedBy { it.place } }
    if (filters.isEmpty()) return
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = Space.tight).padding(bottom = Space.medium), Arrangement.spacedBy(Space.small)) {
        for (filter in filters) Chip(filter.text(), filter in router.filters) { router.toggle(filter) }
    }
}
