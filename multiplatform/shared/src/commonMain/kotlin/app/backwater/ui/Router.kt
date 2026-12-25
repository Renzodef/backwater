package app.backwater.ui

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.runtime.staticCompositionLocalOf
import app.backwater.app.AlbumStars
import app.backwater.app.AppModel
import app.backwater.core.Album
import app.backwater.core.AlbumDetail
import app.backwater.core.Artist
import app.backwater.core.ArtistInfo
import app.backwater.core.LibraryFilter
import app.backwater.core.LibraryKind
import app.backwater.core.Playlist
import app.backwater.core.QueueItem
import app.backwater.core.Song

enum class HistoryRow { Recent, Most, Rediscover }

enum class PlayerPanel { Cover, Lyrics, Queue }

/** Everything is on the first page. Only what has to be typed, and the long text of the licenses, open another one. */
enum class SettingsPage { Main, Server, Licenses }

/** What the album page says about its stars. */
sealed interface StarSearch {
    data object Finished : StarSearch
    data object Running : StarSearch
    data class Stopped(val reason: AlbumStars.Reason) : StarSearch
}

/** A page above the library. It keeps what it has loaded, so that it is all there when someone comes back to it. */
sealed class Page {
    val list = LazyListState()
    val id: String = "page.${count++}"

    class OfAlbum(val album: Album) : Page() {
        var detail by mutableStateOf<AlbumDetail?>(null)
        var hasFailed by mutableStateOf(false)
        var related by mutableStateOf(emptyList<Album>())
        /** The songs with a star. */
        var popular by mutableStateOf(emptySet<String>())
        var starSearch by mutableStateOf<StarSearch>(StarSearch.Finished)
        /** Goes up when the stars are asked for from the menu. */
        var recalculations by mutableIntStateOf(0)
        var answeredRecalculations = 0
    }

    class OfArtist(val artist: Artist) : Page() {
        var albums by mutableStateOf<List<Album>?>(null)
        var info by mutableStateOf<ArtistInfo?>(null)
        var isBiographyOpen by mutableStateOf(false)
    }

    class OfPlaylist(val playlist: Playlist) : Page() {
        /** As the server has them. Null until they are here. */
        var entries by mutableStateOf<List<Entry>?>(null)
        var name by mutableStateOf(playlist.name)
        var hasFailed by mutableStateOf(false)
        /** While songs are moved by hand. */
        var isMoving by mutableStateOf(false)
    }

    class OfShelf(val row: HistoryRow) : Page()

    class Search : Page()

    private companion object {
        var count = 0
    }
}

/** A song can be in a playlist more than once, so each place has a name of its own. */
class Entry(val song: Song, val id: String = QueueItem.newId())

/** What is asked in a window of its own. */
sealed interface Question {
    data class NewPlaylist(val songs: List<Song>) : Question
    data class Rename(val playlist: Playlist) : Question
    data class Delete(val playlist: Playlist) : Question
    data class AddTo(val songs: List<Song>) : Question
    data object DownloadFavorites : Question
    data object RemoveDownloads : Question
    data object SignOut : Question
}

/** Where someone is in the app. */
class Router(private val model: AppModel) {
    val pages: SnapshotStateList<Page> = mutableStateListOf()
    val library = LazyListState()
    /** What the main screen shows, kept while another page covers it. */
    internal var listing by mutableStateOf<Pair<Listing.Request, Listing>?>(null)

    var query by mutableStateOf("")
        private set
    val needle: String get() = query.trim()
    /** How many fields for text have the cursor in them. */
    var typing by mutableIntStateOf(0)
    var isSearchFocused by mutableStateOf(false)
    /** Asks the search field to take or give back the cursor. */
    var focusRequests by mutableIntStateOf(0)
        private set
    var blurRequests by mutableIntStateOf(0)
        private set
    private val chosen = mutableStateOf(emptySet<LibraryFilter>())

    var isPlayerOpen by mutableStateOf(false)
    var panel by mutableStateOf(PlayerPanel.Cover)
    var isAligning by mutableStateOf(false)
    /** The songs of the queue that are ticked. Null while the queue is not being edited. */
    var ticked by mutableStateOf<Set<String>?>(null)

    val settings: SnapshotStateList<SettingsPage> = mutableStateListOf()
    var question by mutableStateOf<Question?>(null)

    val kind: LibraryKind get() = model.preferences.libraryKind
    val filters: Set<LibraryFilter> get() = chosen.value
    val filtersInUse: Set<LibraryFilter> by derivedStateOf { chosen.value.filter { it.appliesTo(kind) }.toSet() }
    /** Those with something to show, and those in use, so that each can be taken off again. */
    val usefulFilters: List<LibraryFilter> get() = (filters + listing?.second?.suggestions.orEmpty()).sorted()
    val isSearching: Boolean get() = isSearchFocused || query.isNotEmpty()

    val canGoBack: Boolean get() = question != null || settings.isNotEmpty() || isPlayerOpen || pages.isNotEmpty() || query.isNotEmpty() || isSearchFocused || filters.isNotEmpty()

    /** One step back. False when there is nothing to go back to. */
    fun back(): Boolean {
        when {
            question != null -> question = null
            settings.isNotEmpty() -> settings.removeAt(settings.lastIndex)
            isPlayerOpen && ticked != null -> ticked = null
            isPlayerOpen -> isPlayerOpen = false
            isSearchFocused && query.isEmpty() -> blurRequests++
            pages.lastOrNull() is Page.Search -> closeSearch()
            pages.isNotEmpty() -> pages.removeAt(pages.lastIndex)
            filters.isNotEmpty() -> chosen.value = emptySet()
            else -> return false
        }
        return true
    }

    fun open(page: Page) {
        isPlayerOpen = false
        if (isSearchFocused) blurRequests++
        val top = pages.lastOrNull()
        val isSame = when (page) {
            is Page.OfAlbum -> (top as? Page.OfAlbum)?.album?.id == page.album.id
            is Page.OfArtist -> (top as? Page.OfArtist)?.artist?.id == page.artist.id
            is Page.OfPlaylist -> (top as? Page.OfPlaylist)?.playlist?.id == page.playlist.id
            is Page.OfShelf -> (top as? Page.OfShelf)?.row == page.row
            is Page.Search -> top is Page.Search
        }
        if (!isSame) pages += page
    }

    fun open(album: Album) = open(Page.OfAlbum(album))
    fun open(artist: Artist) = open(Page.OfArtist(artist))
    fun open(playlist: Playlist) = open(Page.OfPlaylist(playlist))

    fun openAlbum(song: Song) {
        song.albumId?.let { open(Album(it, song.album.orEmpty(), song.artist, song.artistId, song.coverArt)) }
    }

    fun openArtist(song: Song) {
        song.artistId?.let { open(Artist(it, song.artist.orEmpty())) }
    }

    fun show(kind: LibraryKind) {
        if (kind == this.kind) library.requestScrollToItem(0) else model.change { it.copy(libraryKind = kind) }
    }

    // Search

    fun search(text: String) {
        query = text
        val place = pages.indexOfFirst { it is Page.Search }
        when {
            needle.isEmpty() -> if (place >= 0) pages.removeRange(place, pages.size)
            // Whoever types again from a result goes back to the results.
            place >= 0 -> {
                if (place < pages.lastIndex) pages.removeRange(place + 1, pages.size)
                pages[place].list.requestScrollToItem(0)
            }
            else -> pages += Page.Search()
        }
    }

    fun startSearch() {
        isPlayerOpen = false
        settings.clear()
        focusRequests++
    }

    fun closeSearch() {
        query = ""
        blurRequests++
        pages.removeAll { it is Page.Search }
    }

    /** Whether there is text to take away while the search itself is on the screen, and not a page opened from it. */
    val canClearSearch: Boolean get() = query.isNotEmpty() && (pages.isEmpty() || pages.last() is Page.Search)

    /** Empties the field and leaves it ready for other words. */
    private fun clearSearch() {
        search("")
        focusRequests++
    }

    /** The first press takes the text away, the next one closes the search. */
    fun clearOrCloseSearch() = if (canClearSearch) clearSearch() else closeSearch()

    /** The key on a computer does the same as the button in the field, and else goes one step back. */
    fun escape(): Boolean {
        if (question != null || settings.isNotEmpty() || isPlayerOpen || !canClearSearch) return back()
        clearSearch()
        return true
    }

    fun toggle(filter: LibraryFilter) {
        chosen.value = if (filter in filters) filters - filter else filters + filter
        if (needle.isEmpty()) {
            pages.clear()
            library.requestScrollToItem(0)
        }
    }

    fun clearFilters() {
        chosen.value = emptySet()
    }

    // Player and settings

    fun openPlayer(panel: PlayerPanel? = null) {
        if (model.player.currentSong == null) return
        if (panel != null) this.panel = panel
        isPlayerOpen = true
    }

    fun openSettings(vararg pages: SettingsPage = arrayOf(SettingsPage.Main)) {
        settings.clear()
        settings += pages
    }

    /** After signing out nothing of the old library is left on the screen. */
    fun reset() {
        pages.clear()
        settings.clear()
        query = ""
        chosen.value = emptySet()
        isPlayerOpen = false
        question = null
        listing = null
    }
}

val LocalModel = staticCompositionLocalOf<AppModel> { error("No model") }
val LocalRouter = staticCompositionLocalOf<Router> { error("No router") }
/** Phones and narrow windows. */
val LocalCompact = compositionLocalOf { true }
