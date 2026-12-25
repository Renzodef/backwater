package app.backwater.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.backwater.app.CoverDetail
import app.backwater.app.LyricsSize
import app.backwater.core.Formatting
import app.backwater.core.Lyrics
import app.backwater.core.QueueItem
import app.backwater.core.RepeatMode
import app.backwater.core.Song
import app.backwater.design.Colors
import app.backwater.design.Eyebrow
import app.backwater.design.IconButton
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.LoadingRow
import app.backwater.design.Motion
import app.backwater.design.Placeholder
import app.backwater.design.Radius
import app.backwater.design.Space
import app.backwater.design.TextButton
import app.backwater.design.Theme
import app.backwater.design.WithColors
import app.backwater.design.pressable
import app.backwater.design.softShadow
import app.backwater.player.LyricsState
import app.backwater.player.SleepTimer
import app.backwater.resources.*
import kotlin.math.roundToInt
import kotlin.time.Clock
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.jetbrains.compose.resources.stringResource

/** The whole screen for the song that plays. It is always dark, with the colors of its cover. */
@Composable
fun NowPlaying() = WithColors(Colors.onArtwork) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val playing = model.player.currentSong
    LaunchedEffect(playing == null) { if (playing == null) router.isPlayerOpen = false }
    var last by remember { mutableStateOf(playing) }
    if (playing != null) last = playing
    val song = last ?: return@WithColors
    val scope = rememberCoroutineScope()
    val pull = remember { Animatable(0f) }
    BoxWithConstraints(
        // Pulled down it gives way and closes.
        Modifier.fillMaxSize().graphicsLayer { translationY = pull.value }.draggable(
            rememberDraggableState { amount -> scope.launch { pull.snapTo((pull.value + amount).coerceAtLeast(0f)) } }, Orientation.Vertical,
            onDragStopped = { speed -> if (pull.value > 220f || (speed > 1400f && pull.value > 40f)) router.isPlayerOpen = false else pull.animateTo(0f, Motion.settle()) },
        ),
    ) {
        val isWide = maxWidth > 760.dp && maxWidth > maxHeight
        Backdrop(song.coverArt)
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            TopBar(song)
            if (isWide) Wide(song, Modifier.weight(1f)) else Tall(song, Modifier.weight(1f))
        }
    }
}

@Composable
private fun Backdrop(cover: String?) {
    val colors = coverColors(cover) ?: CoverColors.neutral
    val corners = List(4) { animateColorAsState(colors.behindText(it), tween(900)).value }
    Canvas(Modifier.fillMaxSize().background(Color(0xFF0D0D0E)).clickable(null, null, enabled = false) {}) {
        val reach = maxOf(size.width, size.height) * 0.85f
        drawRect(Brush.verticalGradient(listOf(corners[0], corners[3])))
        val places = listOf(Offset(0f, 0f), Offset(size.width, 0f), Offset(0f, size.height), Offset(size.width, size.height))
        places.forEachIndexed { index, place -> drawRect(Brush.radialGradient(listOf(corners[index].copy(alpha = 0.9f), corners[index].copy(alpha = 0f)), place, reach)) }
        drawRect(Color.Black.copy(alpha = 0.18f))
    }
}

@Composable
private fun TopBar(song: Song) = Row(Modifier.fillMaxWidth().padding(start = Space.medium, end = Space.medium, top = Space.small), verticalAlignment = Alignment.CenterVertically) {
    val router = LocalRouter.current
    val timer = LocalModel.current.player.sleepTimer
    val menu = rememberMenu()
    IconButton(Icons.ChevronDown, stringResource(Res.string.close), color = Theme.colors.ink) { router.isPlayerOpen = false }
    Column(Modifier.weight(1f).heightIn(min = 44.dp).pressable(0.98f, isEnabled = song.albumId != null) { router.openAlbum(song) }, Arrangement.Center, Alignment.CenterHorizontally) {
        if (timer == null) {
            Eyebrow(stringResource(Res.string.playing_from), color = Theme.colors.inkFaint)
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(Space.tight), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Moon, stringResource(Res.string.sleep_timer), Modifier.size(13.dp), Theme.colors.inkSoft)
                Line(timerText(timer), Theme.letters.caption.copy(fontFeatureSettings = "tnum"), Theme.colors.inkSoft)
            }
        }
        LinkedName(song.album.orEmpty(), song.albumId != null, Theme.letters.footnote.copy(fontWeight = Theme.letters.name.fontWeight), Theme.colors.ink)
    }
    WithMenu(menu, {
        MoreItems(stringResource(Res.string.sleep_timer), Icons.Moon) { TimerItems(this@WithMenu) }
        MenuSeparator()
        SongItems(song)
    }) { IconButton(Icons.More, stringResource(Res.string.more), color = Theme.colors.ink) { menu.open() } }
}

@Composable
private fun TimerItems(scope: MenuScope) = with(scope) {
    val player = LocalModel.current.player
    for (minutes in listOf(15, 30, 45, 60, 90)) MenuItem(stringResource(Res.string.minutes, minutes)) { player.sleepAfter(minutes.minutes) }
    MenuItem(stringResource(Res.string.at_the_end_of_the_song)) { player.setTimer(SleepTimer.EndOfSong) }
    if (player.sleepTimer != null) MenuItem(stringResource(Res.string.turn_off), Icons.Close) { player.setTimer(null) }
}

@Composable
private fun timerText(timer: SleepTimer): String = when (timer) {
    SleepTimer.EndOfSong -> stringResource(Res.string.end_of_the_song)
    is SleepTimer.At -> produceState((timer.time - Clock.System.now()).inWholeSeconds.toInt(), timer) {
        while (true) {
            value = (timer.time - Clock.System.now()).inWholeSeconds.toInt().coerceAtLeast(0)
            delay(500)
        }
    }.value.let(Formatting::duration)
}

/** A name with a small arrow when it leads to a page. */
@Composable
private fun LinkedName(name: String, isLink: Boolean, style: androidx.compose.ui.text.TextStyle, color: Color) = Row(horizontalArrangement = Arrangement.spacedBy(Space.tight), verticalAlignment = Alignment.CenterVertically) {
    Line(name, style, color, Modifier.weight(1f, fill = false))
    if (isLink && name.isNotEmpty()) Icon(Icons.ChevronRight, null, Modifier.size(12.dp), color.copy(alpha = color.alpha * 0.6f))
}

@Composable
private fun Tall(song: Song, modifier: Modifier) = Column(modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
    val router = LocalRouter.current
    AnimatedContent(router.panel, Modifier.weight(1f).fillMaxWidth(), { fadeIn(tween(260)) togetherWith fadeOut(tween(200)) }, Alignment.Center) { panel ->
        when (panel) {
            PlayerPanel.Cover -> Box(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = Space.large), Alignment.Center) { BigCover(song) }
            PlayerPanel.Lyrics -> LyricsPanel()
            PlayerPanel.Queue -> QueuePanel()
        }
    }
    Column(Modifier.widthIn(max = 520.dp).padding(horizontal = 28.dp).padding(bottom = Space.medium), Arrangement.spacedBy(Space.standard)) {
        Controls(song)
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
            PanelToggle(stringResource(Res.string.lyrics), PlayerPanel.Lyrics, PlayerPanel.Cover)
            PanelToggle(stringResource(Res.string.queue), PlayerPanel.Queue, PlayerPanel.Cover)
        }
    }
}

@Composable
private fun Wide(song: Song, modifier: Modifier) = Row(modifier.fillMaxWidth().padding(bottom = Space.large)) {
    val router = LocalRouter.current
    Box(Modifier.weight(1f).fillMaxHeight(), Alignment.Center) {
        Column(Modifier.widthIn(max = 440.dp).padding(horizontal = 44.dp), Arrangement.spacedBy(Space.large)) {
            Box(Modifier.weight(1f, fill = false).widthIn(max = 420.dp)) { BigCover(song) }
            Controls(song)
        }
    }
    Column(Modifier.weight(1f).fillMaxHeight()) {
        Row(Modifier.padding(horizontal = 28.dp), Arrangement.spacedBy(Space.large)) {
            PanelToggle(stringResource(Res.string.lyrics), PlayerPanel.Lyrics, PlayerPanel.Queue, isOn = router.panel != PlayerPanel.Queue)
            PanelToggle(stringResource(Res.string.queue), PlayerPanel.Queue, PlayerPanel.Lyrics)
        }
        Box(Modifier.weight(1f)) { if (router.panel == PlayerPanel.Queue) QueuePanel() else LyricsPanel() }
    }
}

@Composable
private fun BigCover(song: Song) = Artwork(song.coverArt, CoverDetail.Large, Modifier.softShadow(RoundedCornerShape(Radius.hero), 0.35f, 34.dp), Radius.hero)

@Composable
private fun Controls(song: Song) = Column(verticalArrangement = Arrangement.spacedBy(Space.standard)) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val player = model.player
    val colors = Theme.colors
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(song.title, color = colors.ink, style = Theme.letters.heading, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Box(Modifier.pressable(0.98f, isEnabled = song.artistId != null) { router.openArtist(song) }.padding(vertical = Space.tight)) {
                LinkedName(song.artist.orEmpty(), song.artistId != null, Theme.letters.body, colors.inkSoft)
            }
        }
        HeartButton(song)
    }
    Scrubber(player)
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        val isShuffled = player.queue.isShuffled
        val repeat = player.queue.repeatMode
        IconButton(Icons.Shuffle, stringResource(Res.string.shuffle), Modifier.semantics { selected = isShuffled }, color = if (isShuffled) colors.accent else colors.inkFaint) { player.setShuffled(!isShuffled) }
        IconButton(Icons.Previous, stringResource(Res.string.previous), size = 56.dp, iconSize = 32.dp, color = colors.ink, onClick = player::previous)
        Box(Modifier.size(76.dp).background(Color.White.copy(alpha = 0.16f), CircleShape), Alignment.Center) { PlayButton(player, 76.dp, 34.dp) }
        IconButton(Icons.Next, stringResource(Res.string.next), size = 56.dp, iconSize = 32.dp, color = colors.ink, onClick = player::next)
        val label = when (repeat) {
            RepeatMode.Off -> Res.string.repeat_off
            RepeatMode.All -> Res.string.repeat_all
            RepeatMode.One -> Res.string.repeat_one
        }
        IconButton(if (repeat == RepeatMode.One) Icons.RepeatOne else Icons.Repeat, stringResource(label), color = if (repeat == RepeatMode.Off) colors.inkFaint else colors.accent) { player.setRepeat(repeat.next) }
    }
}

@Composable
private fun PanelToggle(title: String, panel: PlayerPanel, fallback: PlayerPanel, isOn: Boolean = LocalRouter.current.panel == panel) {
    val router = LocalRouter.current
    val alpha by animateFloatAsState(if (isOn) 1f else 0f)
    Column(
        Modifier.defaultMinSize(minWidth = 72.dp, minHeight = 44.dp).pressable(0.94f) { router.panel = if (isOn) fallback else panel }.semantics { selected = isOn },
        Arrangement.spacedBy(5.dp, Alignment.CenterVertically), Alignment.CenterHorizontally,
    ) {
        Eyebrow(title, color = Theme.colors.ink.copy(alpha = 0.55f + 0.45f * alpha))
        Box(Modifier.size(4.dp).alpha(alpha).background(Theme.colors.accent, CircleShape))
    }
}

// Lyrics

@Composable
private fun LyricsPanel() {
    val model = LocalModel.current
    val player = model.player
    Box(Modifier.fillMaxSize(), Alignment.Center) {
        when (val state = player.lyrics) {
            LyricsState.Loading -> LoadingRow()
            LyricsState.Missing -> Placeholder(Icons.Lyrics, stringResource(Res.string.no_lyrics), stringResource(Res.string.no_lyrics_text))
            is LyricsState.Loaded -> {
                LyricsList(state.lyrics, player.lyricIndex, model.preferences.lyricsSize, player::seekToLyric)
                val song = player.currentSong
                if (state.lyrics.isSynced && song != null) Aligner(song, Modifier.align(Alignment.BottomEnd).padding(horizontal = Space.screen, vertical = Space.tight))
            }
        }
    }
}

@Composable
private fun LyricsList(lyrics: Lyrics, current: Int?, size: LyricsSize, onSeek: (Double) -> Unit) {
    val list = rememberLazyListState()
    var height by remember { mutableIntStateOf(0) }
    LaunchedEffect(lyrics, current, height, size) {
        if (!lyrics.isSynced || height == 0) return@LaunchedEffect
        val line = (current ?: 0).coerceIn(0, lyrics.lines.lastIndex.coerceAtLeast(0))
        val offset = -(height * 0.32f).roundToInt() + with(list.layoutInfo) { beforeContentPadding }
        // Nothing should run through the whole song when the lyrics open.
        val isNear = list.layoutInfo.visibleItemsInfo.any { it.index == line }
        if (isNear) list.animateScrollToItem(line, offset) else list.scrollToItem(line, offset)
    }
    val points = when (size) {
        LyricsSize.Small -> 20
        LyricsSize.Standard -> 22
        LyricsSize.Large -> 28
        LyricsSize.ExtraLarge -> 34
    } - if (lyrics.isSynced) 0 else 3
    val style = Theme.letters.lyrics(points)
    LazyColumn(
        Modifier.fillMaxSize().onSizeChanged { height = it.height }.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
            drawContent()
            drawRect(Brush.verticalGradient(0f to Color.Transparent, 0.12f to Color.Black, 0.84f to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
        },
        list, PaddingValues(horizontal = 28.dp, vertical = 84.dp), verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        items(lyrics.lines, { it.id }) { line ->
            val shown = when {
                !lyrics.isSynced -> 0.92f
                line.id == current -> 1f
                current != null && line.id < current -> 0.42f
                else -> 0.3f
            }
            val alpha by animateFloatAsState(shown, Motion.settle())
            if (line.text.isBlank()) Spacer(Modifier.height(10.dp))
            else Text(
                line.text, Modifier.fillMaxWidth().graphicsLayer { this.alpha = alpha }
                    .then(line.start?.takeIf { lyrics.isSynced }?.let { start -> Modifier.pressable(0.99f, role = null) { onSeek(start) } } ?: Modifier),
                Theme.colors.ink, style = style,
            )
        }
    }
}

/** Moves the words of one song, for timings that were made for another recording of it. */
@Composable
private fun Aligner(song: Song, modifier: Modifier) {
    val model = LocalModel.current
    val router = LocalRouter.current
    val offset = model.preferences.lyricsOffset(song.id)
    val isOpen = router.isAligning
    fun move(to: Double) = model.change { it.withLyricsOffset(song.id, to) }
    // What is moved next must not be another song by mistake.
    DisposableEffect(song.id) { onDispose { router.isAligning = false } }
    Row(modifier.background(if (isOpen) Color(0xFF3A3A3B) else Theme.colors.surface, CircleShape), verticalAlignment = Alignment.CenterVertically) {
        AnimatedVisibility(isOpen, enter = fadeIn() + expandHorizontally(), exit = fadeOut() + shrinkHorizontally()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(stringResource(Res.string.earlier), Modifier.padding(horizontal = Space.standard), Theme.colors.ink, Theme.letters.name) { move(offset + 0.1) }
                Row(
                    Modifier.defaultMinSize(minWidth = 72.dp, minHeight = 44.dp).pressable(0.96f, isEnabled = offset != 0.0, label = stringResource(Res.string.original_timing)) { move(0.0) },
                    Arrangement.spacedBy(Space.tight, Alignment.CenterHorizontally), Alignment.CenterVertically,
                ) {
                    // Less than nothing means that the words come before their time.
                    Line(shift(-offset), Theme.letters.number, Theme.colors.ink)
                    if (offset != 0.0) Icon(Icons.Undo, null, Modifier.size(14.dp), Theme.colors.ink)
                }
                TextButton(stringResource(Res.string.later), Modifier.padding(horizontal = Space.standard), Theme.colors.ink, Theme.letters.name) { move(offset - 0.1) }
            }
        }
        IconButton(
            if (isOpen) Icons.Check else Icons.Align, stringResource(if (isOpen) Res.string.done else Res.string.align_lyrics), iconSize = 20.dp,
            color = if (offset == 0.0 || isOpen) Theme.colors.ink else Theme.colors.accent,
        ) { router.isAligning = !isOpen }
    }
}

// Queue

@Composable
private fun QueuePanel() {
    val router = LocalRouter.current
    val player = LocalModel.current.player
    val upNext = player.queue.upNext
    // A song that started playing in the meantime is no longer up for a choice.
    val ticked = router.ticked?.intersect(upNext.map { it.id }.toSet())
    val isEditing = ticked != null && upNext.isNotEmpty()
    val list = rememberLazyListState()
    val reorder = rememberReorder(list, upNext.map { it.id }, player::moveUpNext)
    LaunchedEffect(upNext.isEmpty()) { if (upNext.isEmpty()) router.ticked = null }
    DisposableEffect(Unit) { onDispose { router.ticked = null } }
    Box(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(top = Space.small, bottom = if (isEditing) 84.dp else Space.standard)) {
            player.queue.current?.let { current ->
                item("title") { Eyebrow(stringResource(Res.string.now_playing), Modifier.padding(horizontal = 28.dp, vertical = Space.small), Theme.colors.inkFaint) }
                item("current") { QueueRow(current, isCurrent = true) }
            }
            item("next") {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 28.dp), Arrangement.spacedBy(Space.standard), Alignment.CenterVertically) {
                    val title = if (!ticked.isNullOrEmpty()) count(Res.plurals.selected, ticked.size) else stringResource(Res.string.up_next)
                    Eyebrow(title, Modifier.weight(1f), Theme.colors.inkFaint)
                    val style = Theme.letters.footnote.copy(fontWeight = Theme.letters.strong.fontWeight)
                    if (isEditing) {
                        val hasAll = ticked.size == upNext.size
                        TextButton(stringResource(if (hasAll) Res.string.deselect_all else Res.string.select_all), color = Theme.colors.ink, style = style) { router.ticked = if (hasAll) emptySet() else upNext.map { it.id }.toSet() }
                        TextButton(stringResource(Res.string.done), color = Theme.colors.ink, style = style) { router.ticked = null }
                    } else if (upNext.isNotEmpty()) {
                        TextButton(stringResource(Res.string.edit), color = Theme.colors.ink, style = style) { router.ticked = emptySet() }
                        TextButton(stringResource(Res.string.clear), color = Theme.colors.ink, style = style, onClick = player::clearUpNext)
                    }
                }
            }
            if (upNext.isEmpty()) item("empty") { Text(stringResource(Res.string.nothing_queued), Modifier.padding(horizontal = 28.dp, vertical = Space.small), Theme.colors.inkSoft, style = Theme.letters.detail) }
            items(upNext, { it.id }) { item ->
                val isTicked = ticked?.let { item.id in it }
                QueueRow(item, false, isTicked, movable(reorder, item.id), { if (!isEditing) Handle(reorder, item.id, stringResource(Res.string.move_songs)) }) {
                    if (ticked == null) player.jump(item.id) else router.ticked = if (item.id in ticked) ticked - item.id else ticked + item.id
                }
            }
        }
        AnimatedVisibility(isEditing, Modifier.align(Alignment.BottomCenter), fadeIn(), fadeOut()) {
            EditBar(!ticked.isNullOrEmpty(), { toEnd -> player.moveUpNext(ticked.orEmpty(), toEnd); router.ticked = emptySet() }) {
                player.remove(ticked.orEmpty())
                router.ticked = emptySet()
            }
        }
    }
}

/** What can be done with the songs that are ticked. */
@Composable
private fun EditBar(isEnabled: Boolean, onMove: (toEnd: Boolean) -> Unit, onRemove: () -> Unit) = Row(
    Modifier.padding(horizontal = 28.dp, vertical = Space.small).widthIn(max = 420.dp).fillMaxWidth().background(Color(0xFF3A3A3B), CircleShape).padding(horizontal = Space.small)
        .alpha(if (isEnabled) 1f else 0.6f),
) {
    @Composable
    fun Action(title: String, icon: ImageVector, onClick: () -> Unit) = Column(
        Modifier.weight(1f).heightIn(min = 56.dp).pressable(isEnabled = isEnabled, onClick = onClick), Arrangement.spacedBy(Space.hair, Alignment.CenterVertically), Alignment.CenterHorizontally,
    ) {
        Icon(icon, null, Modifier.size(20.dp), Theme.colors.ink)
        Line(title, Theme.letters.caption, Theme.colors.ink)
    }
    Action(stringResource(Res.string.queue_next), Icons.PlayNext) { onMove(false) }
    Action(stringResource(Res.string.queue_last), Icons.PlayLast) { onMove(true) }
    Action(stringResource(Res.string.remove), Icons.Trash, onRemove)
}

@Composable
private fun QueueRow(item: QueueItem, isCurrent: Boolean, isTicked: Boolean? = null, modifier: Modifier = Modifier, end: @Composable () -> Unit = {}, onClick: () -> Unit = {}) {
    val player = LocalModel.current.player
    val colors = Theme.colors
    val menu = rememberMenu()
    WithMenu(menu, {
        MenuItem(stringResource(Res.string.play_next), Icons.PlayNext) { player.moveUpNext(setOf(item.id), false) }
        MenuItem(stringResource(Res.string.play_last), Icons.PlayLast) { player.moveUpNext(setOf(item.id), true) }
        MenuSeparator()
        MenuItem(stringResource(Res.string.remove), Icons.Trash, isDangerous = true) { player.remove(setOf(item.id)) }
    }, modifier.fillMaxWidth()) {
        Row(
            Modifier.then(if (isCurrent) Modifier else Modifier.opensMenu(menu).pressable(0.99f, onLongClick = { menu.open() }, onClick = onClick))
                .fillMaxWidth().padding(start = 28.dp, end = if (isCurrent) 28.dp else Space.standard, top = 6.dp, bottom = 6.dp),
            Arrangement.spacedBy(Space.medium), Alignment.CenterVertically,
        ) {
            if (isTicked != null) Icon(if (isTicked) Icons.CheckCircle else Icons.Circle, null, Modifier.size(22.dp), if (isTicked) colors.accent else colors.inkFaint)
            Artwork(item.song.coverArt, CoverDetail.Thumbnail, Modifier.size(44.dp), 4.dp)
            Column(Modifier.weight(1f)) {
                Line(item.song.title, Theme.letters.body, if (isCurrent) colors.accent else colors.ink)
                Line(item.song.artist.orEmpty(), Theme.letters.detail, colors.inkSoft)
            }
            item.song.duration?.let { Line(Formatting.duration(it), Theme.letters.number, colors.inkFaint) }
            end()
        }
    }
}
