package app.backwater

import app.backwater.app.AppModel
import app.backwater.app.DemoLibrary
import app.backwater.app.DesktopPlatform
import app.backwater.app.Favorites
import app.backwater.app.SpokenMatch
import app.backwater.app.SpokenRequest
import app.backwater.app.SpokenRequest.Kind
import app.backwater.app.find
import app.backwater.app.play
import app.backwater.core.Album
import app.backwater.core.AlbumSortKey
import app.backwater.core.SearchHit
import app.backwater.core.SortChoice
import app.backwater.ui.LibraryFolders
import java.io.File
import java.nio.file.Files
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

/** What a car shows, and what is found for words that someone has said. */
class FoldersTest {
    private val folder = Files.createTempDirectory("backwater").toFile()
    private val thread = Executors.newSingleThreadExecutor { Thread(it, "Main").apply { isDaemon = true } }.asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + thread)
    private val server = FakeServer { File("src/desktopTest/resources", it).readBytes() }
    private val language = Locale.getDefault()

    private fun model(isDemo: Boolean) =
        AppModel(DesktopPlatform("test", scope, File(folder, "data"), File(folder, "cache")) { rate -> MemoryOutput(rate) }, scope, isDemo = isDemo)

    private fun demo() = model(isDemo = true).also { DemoLibrary.fill(it, playing = false) }

    private suspend fun signedIn(): AppModel = model(isDemo = false).also {
        it.start()
        it.signIn("", server.address, "listener", "secret")
        until("sync") { it.library.albums.isNotEmpty() && it.library.playlists.isNotEmpty() && !it.isSyncing }
    }

    private fun run(body: suspend () -> Unit) = runBlocking { withContext(thread) { withTimeout(60_000) { body() } } }

    private suspend fun until(what: String, condition: suspend () -> Boolean) {
        repeat(1500) {
            if (condition()) return
            delay(10)
        }
        error("Did not happen: $what")
    }

    private fun AppModel.queued() = player.queue.items.map { it.song.id }

    @BeforeTest
    fun speakEnglish() = Locale.setDefault(Locale.ENGLISH)

    @AfterTest
    fun cleanUp() {
        Locale.setDefault(language)
        scope.cancel()
        server.close()
        folder.deleteRecursively()
    }

    // Folders

    @Test
    fun theFirstLevelIsAlbumsArtistsAndPlaylists() = run {
        val folders = LibraryFolders(demo())
        assertEquals(listOf("Albums", "Artists", "Playlists"), folders.entries(LibraryFolders.ROOT)?.map { it.title })
        assertEquals(LibraryFolders.sections, folders.entries(LibraryFolders.ROOT)?.map { it.id })
        val playlists = assertNotNull(folders.entries("playlists"))
        assertEquals("Favorites", playlists.first().title)
        assertEquals("5 songs", playlists.first().subtitle)
        assertEquals(DemoLibrary.playlists.map { it.name }.sorted(), playlists.drop(1).map { it.title })
        Locale.setDefault(Locale.ITALIAN)
        assertEquals(listOf("Album", "Artisti", "Playlist"), folders.entries(LibraryFolders.ROOT)?.map { it.title })
    }

    @Test
    fun theOrderIsTheOneOfThePhone() = run {
        val model = demo()
        val folders = LibraryFolders(model)
        model.change { it.copy(albumOrder = SortChoice(AlbumSortKey.Title, true)) }
        val albums = assertNotNull(folders.entries("albums"))
        assertEquals(model.visibleAlbums.size, albums.size)
        assertEquals("Q", albums.first { it.title == "A Quiet Engine" }.heading)
        assertEquals(albums.mapNotNull { it.heading }.distinct().sorted(), albums.mapNotNull { it.heading }.distinct())
        // The number of plays has no headings.
        model.change { it.copy(albumOrder = SortChoice(AlbumSortKey.PlayCount, false)) }
        assertTrue(assertNotNull(folders.entries("albums")).all { it.heading == null })
    }

    @Test
    fun aLongListBecomesFolders() = run {
        val model = demo()
        val folders = LibraryFolders(model)
        model.library.albums = List(1000) { Album("x/$it", "${'K' + it % 5} record ${it.toString().padStart(4, '0')}%", artist = "Brask") }
        model.change { it.copy(albumOrder = SortChoice(AlbumSortKey.Title, true)) }
        val letters = assertNotNull(folders.entries("albums"))
        assertEquals(listOf("K", "L", "M", "N", "O"), letters.map { it.title })
        assertEquals(200, folders.entries(letters[1].id)?.size)
        assertEquals("L", folders.entry(letters[1].id)?.title)
        // Names with signs survive the way to the car and back.
        assertEquals("L record 0001%", folders.entry(folders.entries(letters[1].id)!!.first().id)?.title)
        model.change { it.copy(albumOrder = SortChoice(AlbumSortKey.PlayCount, false)) }
        val parts = assertNotNull(folders.entries("albums"))
        assertEquals(listOf("1–300", "301–600", "601–900", "901–1000"), parts.map { it.title })
        assertEquals(100, folders.entries(parts.last().id)?.size)
    }

    @Test
    fun aSongBringsItsAlbumOrPlaylist() = run {
        val model = demo()
        val folders = LibraryFolders(model)
        val album = DemoLibrary.albums.first { it.name == "Second Light" }
        val inside = assertNotNull(folders.entries("album/${album.id}"))
        assertEquals(listOf("Shuffle") + DemoLibrary.songs(album).map { it.title }, inside.map { it.title })
        assertTrue(folders.play(inside[3].id))
        assertEquals(DemoLibrary.songs(album).map { it.id }, model.queued())
        assertEquals("Counterweight", model.player.currentSong?.title)
        assertTrue(model.player.isPlaying)
        assertTrue(folders.play(inside.first().id, starts = false))
        assertTrue(model.player.queue.isShuffled)
        assertFalse(model.player.isPlaying)
        assertEquals(9, model.queued().size)

        val favorites = assertNotNull(folders.entries("playlist/${Favorites.ID}")).filter { it.kind == LibraryFolders.Kind.Song }
        assertTrue(folders.play(favorites[2].id))
        assertEquals(model.library.starred.map { it.id }, model.queued())
        assertEquals(favorites[2].title, model.player.currentSong?.title)
        assertNull(folders.entries("album/of nobody"))
        assertFalse(folders.play("playlist/gone/s1"))
    }

    @Test
    fun anArtistShowsTheNewestAlbumFirst() = run {
        val folders = LibraryFolders(demo())
        val artist = DemoLibrary.artists.first { it.name == "Marea Bassa" }
        val inside = assertNotNull(folders.entries("artist/${artist.id}"))
        assertEquals("Shuffle", inside.first().title)
        val years = inside.drop(1).map { it.subtitle.toInt() }
        assertEquals(years.sortedDescending(), years)
    }

    @Test
    fun aSearchPlaysTheSongItself() = run {
        val model = signedIn()
        val folders = LibraryFolders(model)
        val results = folders.search("second half")
        assertEquals(listOf("Second half"), results.map { it.title })
        assertEquals("Songs", results.single().heading)
        assertTrue(folders.play(results.single().id))
        assertEquals(listOf("s2"), model.queued())
        // The app may have been closed in the meantime.
        assertTrue(LibraryFolders(model).play(results.single().id))
        assertEquals(listOf("Artists", "Albums"), folders.search("metti marea bassa").map { it.heading }.distinct().take(2))
        assertTrue(folders.search("xqzw vrrk").isEmpty())
        model.player.stop()
    }

    @Test
    fun withoutTheServerOnlyDownloadsAreThere() = run {
        val model = signedIn()
        model.download(model.library.album("al1").songs.take(1))
        until("download") { "s1" in model.downloads.index }
        model.change { it.copy(isOffline = true) }
        val folders = LibraryFolders(model)
        assertEquals(listOf("album/al1"), folders.entries("albums")?.map { it.id })
        assertEquals(listOf("First half"), folders.entries("album/al1")?.map { it.title })
        assertEquals(listOf("First half"), folders.search("first").map { it.title })
        assertTrue(folders.play("album/al1/s1"))
        assertEquals(listOf("s1"), model.queued())
        assertTrue(model.player.isPlaying)
        model.player.stop()
    }

    // Voice

    @Test
    fun findsWhatWasAskedByKind() = run {
        val model = demo()
        val artist = DemoLibrary.artists[1]
        val playlist = DemoLibrary.playlists[0]
        val album = DemoLibrary.albums[2]
        assertEquals(SpokenMatch.Hit(SearchHit.OfArtist(artist)), model.find(SpokenRequest(Kind.Artist, artist.name.lowercase())))
        assertEquals(SpokenMatch.Hit(SearchHit.OfAlbum(album)), model.find(SpokenRequest(Kind.Album, album.name)))
        assertEquals(SpokenMatch.Hit(SearchHit.OfPlaylist(playlist)), model.find(SpokenRequest(Kind.Playlist, playlist.name)))
        // Assistants often give only the artist, or only a name of no kind.
        assertEquals(SpokenMatch.Hit(SearchHit.OfArtist(artist)), model.find(SpokenRequest(artist = artist.name)))
        assertEquals(SpokenMatch.Hit(SearchHit.OfArtist(artist)), model.find(SpokenRequest(name = artist.name)))
        assertEquals(SpokenMatch.Hit(SearchHit.OfAlbum(album)), model.find(SpokenRequest(album = album.name)))
        // The artist was heard wrong, the album was not.
        assertEquals(SpokenMatch.Hit(SearchHit.OfAlbum(album)), model.find(SpokenRequest(Kind.Album, album.name, artist = "Nobody at all")))
        assertEquals(SpokenMatch.Anything, model.find(SpokenRequest()))
        assertNull(model.find(SpokenRequest(name = "xqzw vrrk")))
        // The favorites have the name of the language.
        assertEquals(Favorites.ID, ((model.find(SpokenRequest(name = "play favorites")) as SpokenMatch.Hit).hit as SearchHit.OfPlaylist).playlist.id)
    }

    @Test
    fun forgivesANameThatWasHeardALittleWrong() = run {
        val artist = DemoLibrary.artists.first { it.name.length > 7 }
        assertEquals(SpokenMatch.Hit(SearchHit.OfArtist(artist)), demo().find(SpokenRequest(Kind.Artist, artist.name.removeRange(2, 3))))
    }

    @Test
    fun findsAGenre() = run {
        val model = demo()
        assertEquals(SpokenMatch.OfGenre("Jazz"), model.find(SpokenRequest(genre = "jazz")))
        assertEquals(SpokenMatch.OfGenre("Doom Metal"), model.find(SpokenRequest(genre = "metal")))
        assertEquals(SpokenMatch.OfGenre("Jazz"), model.find(SpokenRequest(name = "jazz")))
        assertNull(model.find(SpokenRequest(genre = "polka")))
    }

    @Test
    fun playsWhatWasFound() = run {
        val model = signedIn()
        // Nothing was playing before, so the favorites start.
        assertTrue(model.play(SpokenMatch.Anything))
        assertEquals(listOf("s1"), model.queued())
        assertTrue(model.play(assertNotNull(model.find(SpokenRequest(Kind.Album, "two halves")))))
        assertEquals(listOf("s1", "s2"), model.queued())
        assertTrue(model.player.isPlaying)
        assertTrue(model.play(assertNotNull(model.find(SpokenRequest(Kind.Song, "second half", artist = "marea bassa")))))
        assertEquals(listOf("s2"), model.queued())
        assertTrue(model.play(assertNotNull(model.find(SpokenRequest(genre = "folk")))))
        assertEquals(listOf("s1", "s2"), model.queued().sorted())
        // Without a name the same queue goes on.
        model.player.pause()
        val before = model.queued()
        assertTrue(model.play(SpokenMatch.Anything))
        assertEquals(before, model.queued())
        assertTrue(model.player.isPlaying)
        // The play button comes later when a car asks.
        assertTrue(model.play(assertNotNull(model.find(SpokenRequest(name = "two halves"))), starts = false))
        assertFalse(model.player.isPlaying)
        model.player.resume()
        assertTrue(model.player.isPlaying)
        model.player.stop()
    }
}
