package app.backwater

import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.test.ComposeUiTest
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.KeyInjectionScope
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performMouseInput
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.test.rightClick
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.v2.runDesktopComposeUiTest
import androidx.compose.ui.test.withKeyDown
import androidx.compose.ui.unit.dp
import app.backwater.app.AppModel
import app.backwater.app.DemoLibrary
import app.backwater.app.DesktopPlatform
import app.backwater.app.Platform
import app.backwater.app.ThemeChoice
import app.backwater.audio.AudioEngine
import app.backwater.audio.SilentEngine
import app.backwater.core.AlbumSortKey
import app.backwater.core.GroupTitle
import app.backwater.core.LibraryKind
import app.backwater.core.SortChoice
import app.backwater.design.BackwaterTheme
import app.backwater.ui.BackwaterApp
import app.backwater.ui.EndButton
import app.backwater.ui.JumpScale
import app.backwater.ui.Page
import app.backwater.ui.PlayerPanel
import app.backwater.ui.Router
import app.backwater.ui.SettingsPage
import app.backwater.ui.Stop
import app.backwater.ui.shortcut
import java.nio.file.Files
import java.util.Locale
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel

/** Uses the app with a finger, a mouse and a keyboard, without a window. */
@OptIn(ExperimentalTestApi::class, ExperimentalComposeUiApi::class)
class UseTest {
    private class TestPlatform(base: DesktopPlatform, private val scope: CoroutineScope, override val isPhone: Boolean) : Platform by base {
        override fun makeEngine(): AudioEngine = SilentEngine(scope)
    }

    private val focus = FocusRequester()

    /** In the app the window gets the keys, whatever is chosen in it. */
    private fun ComposeUiTest.keys(press: KeyInjectionScope.() -> Unit) {
        runOnUiThread { focus.requestFocus() }
        onRoot().performKeyInput(press)
    }

    private fun use(width: Int, height: Int, isPhone: Boolean, actions: ComposeUiTest.(AppModel, Router) -> Unit) = runDesktopComposeUiTest(width, height) {
        val before = Locale.getDefault()
        Locale.setDefault(Locale.ENGLISH)
        val folder = Files.createTempDirectory("use").toFile()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        try {
            val (model, router) = runOnUiThread {
                val model = AppModel(TestPlatform(DesktopPlatform("1.0.0", scope, folder.resolve("data"), folder.resolve("cache")), scope, isPhone), scope, isDemo = true)
                DemoLibrary.fill(model, playing = false)
                        model to Router(model)
            }
            setContent {
                Box(Modifier.onPreviewKeyEvent { shortcut(it, model, router) }.focusRequester(focus).focusable()) { BackwaterApp(model, router) }
            }
            actions(model, router)
        } finally {
            scope.cancel()
            folder.deleteRecursively()
            Locale.setDefault(before)
        }
    }

    private fun ComposeUiTest.button(label: String) = onAllNodesWithContentDescription(label).onFirst()
    private fun ComposeUiTest.text(text: String) = onAllNodesWithText(text).onFirst()
    private fun ComposeUiTest.until(what: String, condition: () -> Boolean) = waitUntil(what, 5_000, condition)

    @Test
    fun aPhone() = use(390, 844, isPhone = true) { model, router ->
        // An album, a song, the player and back again.
        onAllNodes(hasContentDescription("Iron Meadow", substring = true)).onFirst().performClick()
        until("album") { onAllNodesWithText("Black Barn").fetchSemanticsNodes().isNotEmpty() }
        assertIs<Page.OfAlbum>(router.pages.single())
        text("Black Barn").performClick()
        until("song") { model.player.isPlaying }
        assertEquals("Black Barn", model.player.currentSong?.title)
        assertEquals(3, model.player.queue.upNext.size)
        button("Pause").performClick()
        until("pause") { !model.player.isPlaying }
        router.openPlayer()
        until("player") { onAllNodesWithText("QUEUE").fetchSemanticsNodes().isNotEmpty() }
        button("Next").performClick()
        until("next") { model.player.currentSong?.title == "Harrow" }
        text("LYRICS").performClick()
        until("lyrics") { onAllNodesWithText("Ropes asleep along the pier").fetchSemanticsNodes().isNotEmpty() }
        assertEquals(PlayerPanel.Lyrics, router.panel)
        button("Close").performClick()
        until("closed") { !router.isPlayerOpen }
        button("Back").performClick()
        until("library") { router.pages.isEmpty() }
        text("Artists").performClick()
        until("artists") { model.preferences.libraryKind == LibraryKind.Artists }

        // Words find songs, albums and artists.
        onNode(hasSetTextAction()).performClick()
        onNode(hasSetTextAction()).performTextInput("amber")
        until("results") { onAllNodesWithText("Amber Rooms").fetchSemanticsNodes().isNotEmpty() }
        assertTrue(router.back() || router.back())
    }

    private fun ComposeUiTest.type(words: String) = onNode(hasSetTextAction()).performTextInput(words)
    private fun ComposeUiTest.isThere(label: String) = onAllNodesWithContentDescription(label).fetchSemanticsNodes().isNotEmpty()

    @Test
    fun clearingTheTextStaysInTheSearch() = use(390, 844, isPhone = true) { model, router ->
        val before = model.library.albums.first()
        runOnUiThread { router.open(before) }
        onNode(hasSetTextAction()).performClick()
        type("amber")
        until("results") { router.pages.lastOrNull() is Page.Search && onAllNodesWithText("Amber Rooms").fetchSemanticsNodes().isNotEmpty() }
        // The results were scrolled, so the cursor has left the field.
        text("Amber Rooms").performTouchInput {
            down(center)
            repeat(8) { moveBy(Offset(0f, -20f)) }
            up()
        }
        until("the cursor leaves") { !router.isSearchFocused }
        assertFalse(isThere("Close search"))
        button("Clear").performClick()
        until("the empty field has the cursor") { router.query.isEmpty() && router.isSearchFocused }
        until("filters") { onAllNodesWithText("Never played").fetchSemanticsNodes().isNotEmpty() }
        assertTrue(router.isSearching)
        assertEquals(before.id, assertIs<Page.OfAlbum>(router.pages.single()).album.id)

        // Other words can follow at once.
        type("night")
        until("other results") { router.pages.lastOrNull() is Page.Search && router.query == "night" }
        button("Clear").performClick()
        until("empty again") { router.query.isEmpty() && router.isSearchFocused && isThere("Close search") }
        assertFalse(isThere("Clear"))
        button("Close search").performClick()
        until("closed") { !router.isSearching && !isThere("Close search") }
        assertEquals(1, router.pages.size)
    }

    @Test
    fun aPageOpenedFromAResultStaysWhenTheSearchCloses() = use(390, 844, isPhone = true) { _, router ->
        onNode(hasSetTextAction()).performClick()
        type("amber")
        until("results") { onAllNodesWithText("Amber Rooms").fetchSemanticsNodes().isNotEmpty() }
        text("Amber Rooms").performClick()
        until("album") { router.pages.lastOrNull() is Page.OfAlbum && isThere("Close search") }
        assertFalse(isThere("Clear"))
        button("Close search").performClick()
        until("closed") { !router.isSearching }
        assertIs<Page.OfAlbum>(router.pages.single())
    }

    @Test
    fun escapeEmptiesTheSearchFirst() = use(1240, 800, isPhone = false) { _, router ->
        keys { withKeyDown(Key.CtrlLeft) { pressKey(Key.F) } }
        until("search") { router.isSearchFocused }
        type("night")
        until("results") { router.pages.lastOrNull() is Page.Search }
        onNode(hasSetTextAction()).performKeyInput { pressKey(Key.Escape) }
        until("empty") { router.query.isEmpty() && router.isSearchFocused && router.pages.isEmpty() }
        onNode(hasSetTextAction()).performKeyInput { pressKey(Key.Escape) }
        until("closed") { !router.isSearching }
    }

    /** Where the marks are, in the pixels of the screen. */
    private fun ComposeUiTest.scale() = onNodeWithTag("scale").fetchSemanticsNode().boundsInRoot

    private fun scale(width: Int, height: Int, isPhone: Boolean) = use(width, height, isPhone) { model, router ->
        fun first() = router.library.firstVisibleItemIndex
        fun hasScale() = onAllNodesWithTag("scale").fetchSemanticsNodes().isNotEmpty()
        until("library") { router.listing?.second?.stops.orEmpty().size > 3 }
        val listing = router.listing!!.second
        // At the top there is no scale that could take a touch from a cover.
        assertFalse(hasScale())
        runOnUiThread { router.library.requestScrollToItem(12) }
        until("scale") { hasScale() }
        val place = scale()
        assertEquals(if (isPhone) 44f else 32f, place.width)
        assertEquals(width.toFloat(), place.right)

        // A tap on a mark leads to the stop of this mark.
        val marks = JumpScale(place.height.toDouble(), listing.stops.size, 24.0)
        for (slot in listOf(0, marks.slots / 2, marks.slots - 1, 1)) {
            // The left end of the area belongs to it as well.
            onNodeWithTag("scale").performTouchInput { click(Offset(2f, ((slot + 0.5) * place.height / marks.slots).toFloat())) }
            waitForIdle()
            val stop = listing.stops[marks.stopOfSlot(slot)]
            // The last lines of a list cannot come to the top.
            val isAtEnd = !router.library.canScrollForward
            assertTrue(isAtEnd || router.library.layoutInfo.visibleItemsInfo.any { it.index == stop.line + 3 && it.offset in 0..60 }, "Mark $slot leads to line ${first()} and not to ${stop.line + 3}")
            if (slot == marks.slots - 1) assertTrue(router.library.layoutInfo.visibleItemsInfo.any { it.index == stop.line + 3 })
        }
        assertTrue(router.pages.isEmpty(), "The tap has opened what lies below")

        // A finger that moves takes the list along and shows where it is.
        onNodeWithTag("scale").performTouchInput {
            down(topCenter)
            repeat(10) { moveBy(Offset(0f, height / 10f)) }
        }
        waitForIdle()
        assertTrue(first() > 12)
        assertTrue(onAllNodesWithText(name(listing.stops.last())).fetchSemanticsNodes().isNotEmpty())
        onNodeWithTag("scale").performTouchInput { up() }
        runOnUiThread { router.library.requestScrollToItem(0) }
        until("the scale leaves") { !hasScale() }

        // Few entries need no scale.
        runOnUiThread { model.change { it.copy(libraryKind = LibraryKind.Playlists) } }
        until("playlists") { router.listing?.second?.kind == LibraryKind.Playlists }
        assertFalse(hasScale())
    }

    private fun name(stop: Stop) = when (val title = stop.title) {
        is GroupTitle.Month -> java.time.YearMonth.of(title.year, title.month).format(java.time.format.DateTimeFormatter.ofPattern("MMMM yyyy", Locale.ENGLISH))
        is GroupTitle.Letter -> title.letter
        is GroupTitle.Year -> title.year.toString()
        else -> error("No name")
    }

    @Test
    fun theScaleOfAPhone() = scale(390, 844, isPhone = true)

    /** Up and down with a finger, as far as three quarters of the screen. */
    private fun ComposeUiTest.swipe(isDown: Boolean) = onRoot().performTouchInput {
        val low = Offset(centerX / 2, height * 0.7f)
        val high = Offset(centerX / 2, height * 0.15f)
        swipe(if (isDown) low else high, if (isDown) high else low, 120)
    }

    @Test
    fun aButtonLeadsToBothEnds() = use(390, 844, isPhone = true) { _, router ->
        val list = router.library
        until("library") { router.listing?.second?.stops.orEmpty().size > 3 }
        assertFalse(isThere("Go to the end") || isThere("Go to the top"))
        repeat(3) { swipe(isDown = true) }
        until("the way down") { isThere("Go to the end") }
        // It follows the finger.
        swipe(isDown = false)
        until("the way up") { isThere("Go to the top") && !isThere("Go to the end") }
        swipe(isDown = true)
        until("the way down again") { isThere("Go to the end") }
        button("Go to the end").performClick()
        until("the end") { !list.canScrollForward }
        assertTrue(router.pages.isEmpty(), "The tap has opened what lies below")
        // At the end there is only one way.
        until("the way back") { isThere("Go to the top") }
        button("Go to the top").performClick()
        until("the top") { list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset == 0 }
        until("nothing left to do") { !isThere("Go to the end") && !isThere("Go to the top") }
    }

    @Test
    fun theNamesBelowTheTitleLeadToTheirPages() = use(390, 844, isPhone = true) { model, router ->
        val album = model.library.albums.first { it.name == "Iron Meadow" }
        runOnUiThread { model.play(album) }
        until("song") { model.player.isPlaying }
        val song = model.player.currentSong!!
        // The player lies above everything else that shows these names.
        fun name(text: String) = onAllNodes(hasText(text) and hasClickAction()).onLast()
        fun openPlayer() {
            runOnUiThread { router.isPlayerOpen = true }
            until("player") { isThere("Close") }
            waitForIdle()
        }
        openPlayer()
        assertTrue(onAllNodesWithText("Playing from", ignoreCase = true).fetchSemanticsNodes().isEmpty())
        name(song.album!!).performClick()
        until("album") { !router.isPlayerOpen && (router.pages.lastOrNull() as? Page.OfAlbum)?.album?.id == song.albumId }
        openPlayer()
        name(song.artist!!).performClick()
        until("artist") { !router.isPlayerOpen && router.pages.lastOrNull() is Page.OfArtist }
    }

    /** A page of about three screens, where one line more or less in sight must not take the button away. */
    @Test
    fun theButtonStaysOnTheWholeWayDown() = runDesktopComposeUiTest(390, 844) {
        val before = Locale.getDefault()
        Locale.setDefault(Locale.ENGLISH)
        try {
            val list = LazyListState()
            setContent {
                BackwaterTheme(ThemeChoice.Light, isPhone = true) {
                    Box(Modifier.fillMaxSize()) {
                        LazyColumn(Modifier.fillMaxSize(), list) { items(20) { Box(Modifier.fillMaxWidth().height(150.dp)) } }
                        EndButton(list, 0.dp)
                    }
                }
            }
            // Slowly, and with a rest at the end, so that the list does not run on by itself.
            fun drag() = onRoot().performTouchInput {
                down(Offset(centerX, 600f))
                repeat(5) { moveBy(Offset(0f, -20f), 40) }
                advanceEventTime(300)
                moveBy(Offset.Zero)
                up()
            }
            while (list.firstVisibleItemIndex <= 1) drag()
            var steps = 0
            while (list.canScrollForward) {
                drag()
                until("the button after step $steps, at line ${list.firstVisibleItemIndex}") { isThere("Go to the end") || isThere("Go to the top") }
                check(++steps < 80) { "The end does not come" }
            }
            assertTrue(steps > 5, "$steps steps are too few to say anything")
        } finally {
            Locale.setDefault(before)
        }
    }

    @Test
    fun theButtonLeavesWhenTheListRests() = use(390, 844, isPhone = true) { _, router ->
        until("library") { router.listing?.second?.stops.orEmpty().size > 3 }
        repeat(3) { swipe(isDown = true) }
        until("the button") { isThere("Go to the end") }
        until("rest") { !isThere("Go to the end") }
        assertTrue(router.library.firstVisibleItemIndex > 1)
    }

    @Test
    fun theScaleSpellsOutYears() = use(390, 844, isPhone = true) { model, router ->
        runOnUiThread { model.change { it.copy(albumOrder = SortChoice(AlbumSortKey.Year, false)) } }
        until("years") { router.listing?.second?.stops.orEmpty().let { it.size > 3 && it.first().title is GroupTitle.Year } }
        runOnUiThread { router.library.requestScrollToItem(12) }
        until("scale") { onAllNodesWithTag("scale").fetchSemanticsNodes().isNotEmpty() }
        assertEquals(60f, scale().width)
        val stops = router.listing!!.second.stops
        for (stop in listOf(stops.first(), stops.last { it.title is GroupTitle.Year })) assertTrue(onAllNodesWithText(name(stop)).fetchSemanticsNodes().isNotEmpty(), name(stop))
    }

    @Test
    fun anOrderNeedsTwoPlaylistsBesidesFavorites() = use(390, 844, isPhone = true) { model, router ->
        runOnUiThread { model.change { it.copy(libraryKind = LibraryKind.Playlists) } }
        until("playlists") { onAllNodesWithText("by name").fetchSemanticsNodes().isNotEmpty() }
        text("by name").performClick()
        until("orders") { onAllNodesWithText("Number of songs").fetchSemanticsNodes().isNotEmpty() }
        text("Number of songs").performClick()
        until("order") { onAllNodesWithText("most songs").fetchSemanticsNodes().isNotEmpty() }
        val counts = model.visiblePlaylists.map { it.songCount ?: 0 }.drop(1)
        assertEquals(counts.sortedDescending(), counts)
        runOnUiThread { model.library.playlists = model.library.playlists.take(1) }
        until("nothing to order") { onAllNodesWithText("most songs").fetchSemanticsNodes().isEmpty() }
    }

    @Test
    fun theScaleOfAComputer() = scale(1240, 800, isPhone = false)

    @Test
    fun aQueueInAnotherOrder() = use(390, 844, isPhone = true) { model, router ->
        runOnUiThread {
            model.player.play(DemoLibrary.songs(DemoLibrary.albums.first { it.name == "Iron Meadow" }))
            model.player.pause()
            router.openPlayer(PlayerPanel.Queue)
        }
        until("queue") { onAllNodesWithText("Stone Wall").fetchSemanticsNodes().isNotEmpty() }
        val before = model.player.queue.upNext.map { it.song.title }
        onAllNodesWithContentDescription("Move songs", useUnmergedTree = true).onFirst().performTouchInput {
            down(center)
            repeat(12) { moveBy(Offset(0f, 12f)) }
            up()
        }
        until("moved") { model.player.queue.upNext.map { it.song.title } != before }
        val after = model.player.queue.upNext.map { it.song.title }
        assertEquals(before.toSet(), after.toSet())
        assertTrue(after.indexOf("Iron Meadow") in 1..3, after.toString())
    }

    @Test
    fun aComputer() = use(1240, 800, isPhone = false) { model, router ->
        // The right button of the mouse opens the menu of an album.
        onAllNodes(hasContentDescription("Iron Meadow", substring = true)).onFirst().performMouseInput { rightClick() }
        until("menu") { onAllNodesWithText("Play next").fetchSemanticsNodes().isNotEmpty() }
        text("Play next").performClick()
        until("queue") { !model.player.queue.isEmpty }
        assertEquals("Iron Meadow", model.player.queue.items.first().song.album)

        keys { withKeyDown(Key.CtrlLeft) { pressKey(Key.Comma) } }
        until("settings") { router.settings.singleOrNull() == SettingsPage.Main }
        until("settings") { onAllNodesWithText("Equalizer").fetchSemanticsNodes().isNotEmpty() }
        text("Equalizer").performClick()
        until("presets") { onAllNodesWithText("More bass").fetchSemanticsNodes().isNotEmpty() }
        text("More bass").performClick()
        until("preset") { model.preferences.equalizer.gains[0] > 0 }
        assertTrue(onAllNodes(hasContentDescription("63 Hz")).fetchSemanticsNodes().isEmpty())

        // The own sound begins with the one before, and its bands show up right there.
        text("Equalizer").performClick()
        until("presets") { onAllNodesWithText("Custom").fetchSemanticsNodes().isNotEmpty() }
        text("Custom").performClick()
        until("bands") { onAllNodes(hasContentDescription("63 Hz")).fetchSemanticsNodes().isNotEmpty() }
        waitForIdle()
        assertEquals(5.0, model.preferences.equalizer.gains[0])
        // Each band is an element of its own for a screen reader, and not a part of the page.
        assertEquals(10, onAllNodes(hasContentDescription(" Hz", substring = true)).fetchSemanticsNodes().size)
        val band = onNode(hasContentDescription("1K Hz"))
        // A drag beside the knob belongs to the page.
        band.performTouchInput { swipe(Offset(centerX, height * 0.8f), Offset(centerX, height * 0.6f)) }
        waitForIdle()
        assertEquals(0.0, model.preferences.equalizer.gains[5])
        band.performTouchInput { swipe(center, Offset(centerX, height * 0.25f)) }
        until("own sound") { model.preferences.equalizer.gains[5] > 3 }
        keys { pressKey(Key.Escape) }
        until("closed") { router.settings.isEmpty() }

        keys { withKeyDown(Key.CtrlLeft) { pressKey(Key.F) } }
        until("search") { router.isSearching }
        onNode(hasSetTextAction()).performTextInput("night ferry")
        until("result") { onAllNodesWithText("Kōri Ensemble", substring = true).fetchSemanticsNodes().isNotEmpty() }
        assertFalse(router.pages.isEmpty())
    }

    /** Goes to the end of a list, where the last row must come out from under the dock. */
    private fun ComposeUiTest.assertEndIsClear(place: String, list: LazyListState) {
        until("$place has rows") { list.layoutInfo.totalItemsCount > 1 }
        // A list learns how tall its rows are on the way.
        repeat(3) {
            runOnUiThread { list.requestScrollToItem(list.layoutInfo.totalItemsCount - 1) }
            waitForIdle()
        }
        val layout = list.layoutInfo
        val last = layout.visibleItemsInfo.last()
        assertEquals(layout.totalItemsCount - 1, last.index, place)
        val end = last.offset + last.size + layout.beforeContentPadding
        val dock = onNodeWithTag("dock").fetchSemanticsNode().boundsInRoot
        assertTrue(dock.height > 40, "$place has no dock")
        assertTrue(end <= dock.top, "$place ends at $end, under the dock at ${dock.top}")
    }

    private fun endsAreClear(width: Int, height: Int, isPhone: Boolean) = use(width, height, isPhone) { model, router ->
        fun page() = router.pages.last().list
        fun play() = runOnUiThread {
            model.player.play(DemoLibrary.songs(DemoLibrary.albums.first()))
            model.player.pause()
        }
        val open = listOf<Pair<String, () -> Unit>>(
            "album" to { router.open(DemoLibrary.albums.first { it.name == "Second Light" }) },
            "artist" to { router.open(DemoLibrary.artists[1]) },
            "playlist" to { router.open(DemoLibrary.playlists.first()) },
            "favorites" to { router.open(model.favorites) },
        )
        for (hasSong in listOf(false, true)) {
            if (hasSong) play()
            for (kind in LibraryKind.entries) {
                runOnUiThread { model.change { it.copy(libraryKind = kind) } }
                assertEndIsClear("$kind, song: $hasSong", router.library)
            }
            for ((name, action) in open) {
                runOnUiThread(action)
                assertEndIsClear("$name, song: $hasSong", page())
                runOnUiThread { router.back() }
            }
        }
        // While someone types there are filters above the search field.
        onNode(hasSetTextAction()).performClick()
        until("filters") { router.isSearchFocused && onAllNodesWithText("Never played").fetchSemanticsNodes().isNotEmpty() }
        assertEndIsClear("library with filters", router.library)
        onNode(hasSetTextAction()).performTextInput("a")
        until("results") { router.pages.lastOrNull() is Page.Search }
        assertEndIsClear("results with filters", page())
        for ((name, action) in open) {
            runOnUiThread(action)
            assertEndIsClear("$name from a search", page())
            runOnUiThread { router.back() }
            assertEndIsClear("results after $name", page())
        }
    }

    @Test
    fun pagesOfAPhoneEndAboveTheDock() = endsAreClear(390, 844, isPhone = true)

    @Test
    fun pagesOfAComputerEndAboveTheDock() = endsAreClear(1240, 800, isPhone = false)
}
