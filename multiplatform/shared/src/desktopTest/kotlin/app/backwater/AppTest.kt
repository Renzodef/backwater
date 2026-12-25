package app.backwater

import app.backwater.app.AppModel
import app.backwater.app.CoverDetail
import app.backwater.app.DesktopPlatform
import app.backwater.app.DownloadState
import app.backwater.app.Favorites
import app.backwater.app.Phase
import app.backwater.app.PrivateFile
import app.backwater.core.StreamQuality
import app.backwater.core.SubsonicError
import app.backwater.player.LyricsState
import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.util.concurrent.Executors
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okio.Path.Companion.toOkioPath

/** The whole app without its screens, against a small server and with an output that keeps the sound. */
class AppTest {
    private val folder = Files.createTempDirectory("backwater").toFile()
    private val thread = Executors.newSingleThreadExecutor { Thread(it, "Main").apply { isDaemon = true } }.asCoroutineDispatcher()
    private var scope = CoroutineScope(SupervisorJob() + thread)
    private val outputs = mutableListOf<MemoryOutput>()
    private var server = newServer()

    private fun newServer(port: Int = 0) = FakeServer(port) { File("src/desktopTest/resources", it).readBytes() }

    private fun model() = AppModel(DesktopPlatform("test", scope, File(folder, "data"), File(folder, "cache")) { rate -> MemoryOutput(rate).also { outputs += it } }, scope)

    /** Everything happens on one thread, as in the real app. */
    private fun run(body: suspend () -> Unit) = runBlocking { withContext(thread) { withTimeout(60_000) { body() } } }

    private suspend fun until(what: String, condition: () -> Boolean) {
        repeat(1500) {
            if (condition()) return
            delay(10)
        }
        error("Did not happen: $what")
    }

    private suspend fun signedIn(): AppModel = model().also {
        it.start()
        assertEquals(Phase.SignedOut, it.phase)
        it.signIn("", server.address, "listener", "secret")
        until("sync") { it.library.albums.isNotEmpty() && !it.isSyncing }
    }

    @AfterTest
    fun cleanUp() {
        scope.cancel()
        server.close()
        folder.deleteRecursively()
    }

    @Test
    fun signsInAndRemembersIt() = run {
        val model = model()
        model.start()
        assertFailsWith<SubsonicError.WrongCredentials> { model.signIn("", server.address, "listener", "wrong") }
        assertFailsWith<SubsonicError.InvalidServerUrl> { model.signIn(" ", "", "listener", "secret") }
        model.signIn("", server.address, "listener", "secret")
        until("sync") { model.library.playlists.isNotEmpty() && !model.isSyncing }
        assertEquals(listOf("Two Halves"), model.visibleAlbums.map { it.name })
        assertEquals(listOf(Favorites.ID, "p1"), model.visiblePlaylists.map { it.id })
        assertEquals("navidrome", model.serverInfo?.type)

        val account = File(folder, "data/account.json")
        assertFalse("secret" in account.readText(), "The password is not kept")
        if (File.separatorChar == '/') assertEquals("rw-------", PosixFilePermissions.toString(Files.getPosixFilePermissions(account.toPath())))

        val again = model()
        again.start()
        assertEquals(Phase.Ready, again.phase)
        assertEquals("listener", again.profile?.username)
    }

    @Test
    fun playsAnAlbumWithoutAPause() = run {
        val model = signedIn()
        val songs = model.library.album("al1").songs
        model.play(songs)
        until("second song") { model.player.currentSong?.id == "s2" }
        until("end") { !model.player.isPlaying }
        assertEquals(2 * 88_211, outputs.single().samples().size / 2, "Every sample of both songs, one after the other")
        until("lyrics") { server.requests.any { it.startsWith("getLyricsBySongId") } }
        assertTrue(server.requests.any { it.startsWith("scrobble") && "submission=false" in it })
        assertTrue(server.requests.none { "estimateContentLength" in it })
    }

    @Test
    fun theWordsFollowTheServer() = run {
        server.lyrics = listOf(null to "First", null to "Second")
        val model = signedIn()
        val song = model.library.album("al1").songs.first()
        fun shown() = (model.player.lyrics as? LyricsState.Loaded)?.lyrics
        suspend fun asked(count: Int) = until("question $count") { server.requests.count { it.startsWith("getLyricsBySongId") } >= count }
        model.library.keepLyrics(listOf(song))
        assertEquals(false, model.library.storedLyrics(song)?.isSynced)

        // The file on the server gets its times. The old words are there at once, the new ones take their place.
        server.lyrics = listOf(0 to "First", 1000 to "Second")
        server.lyricsDelay = 400
        model.play(listOf(song))
        until("old words") { shown()?.isSynced == false }
        until("new words") { shown()?.isSynced == true }
        // The copy of the download has followed, also when only that one is left.
        server.lyricsDelay = 0
        until("copy") { runCatching { File(folder, "data").walk().any { it.isFile && "Second" in it.readText() && "\"isSynced\":true" in it.readText() } }.getOrDefault(false) }
        model.clearLibraryData()
        assertEquals(true, model.library.storedLyrics(song)?.isSynced)

        // The same times keep the correction that was made for them. Other times end it.
        model.change { it.withLyricsOffset(song.id, 1.0) }
        model.play(listOf(song))
        asked(3)
        delay(300)
        assertEquals(1.0, model.preferences.lyricsOffset(song.id))
        server.lyrics = listOf(500 to "First", 1500 to "Second")
        model.play(listOf(song))
        until("other times") { shown()?.lines?.first()?.start == 0.5 }
        assertEquals(0.0, model.preferences.lyricsOffset(song.id))

        // Without an answer the copy stays.
        server.hasLyricsFailure = true
        model.play(listOf(song))
        asked(5)
        delay(300)
        assertEquals(0.5, shown()?.lines?.first()?.start)

        // The server says that there are none.
        server.hasLyricsFailure = false
        server.lyrics = emptyList()
        model.play(listOf(song))
        until("no words") { model.player.lyrics == LyricsState.Missing }
        assertNull(model.library.storedLyrics(song))
        model.player.stop()
    }

    /** Android ends an app that waits for the network on its main thread. */
    @Test
    fun theAppGoesOnWhileTheServerThinks() = run {
        val model = signedIn()
        val client = assertNotNull(model.library.client)
        val song = client.album("al1").songs.first()
        server.bodyDelay = 600
        var last = System.nanoTime()
        var longest = 0L
        val clock = scope.launch {
            while (true) {
                val now = System.nanoTime()
                longest = maxOf(longest, (now - last) / 1_000_000)
                last = now
                delay(10)
            }
        }
        assertEquals(true, model.platform.fetcher.hasSound(client.streamUrl(song, StreamQuality.Low)))
        client.album("al1")
        model.platform.fetcher.fetch(client.streamUrl(song, StreamQuality.Low), File(folder, "song").toOkioPath()) {}
        clock.cancel()
        assertTrue(longest < 400, "The app stood still for $longest ms")
    }

    @Test
    fun convertedMusicPlaysToo() = run {
        val model = signedIn()
        model.change { it.copy(wifiQuality = StreamQuality.Low) }
        model.play(model.library.album("al1").songs.take(1))
        until("end") { !model.player.isPlaying }
        assertTrue(server.requests.any { "format=mp3" in it && "maxBitRate=128" in it })
        assertEquals(88_211, outputs.single().samples().size / 2)
    }

    @Test
    fun aServerThatDoesNotConvertSendsTheOriginal() = run {
        server.converts = false
        val model = signedIn()
        until("check") { !model.preferences.serverConverts }
        model.change { it.copy(wifiQuality = StreamQuality.Low, serverConverts = true) }
        model.play(model.library.album("al1").songs.take(1))
        until("end") { !model.player.isPlaying }
        assertEquals(88_211, outputs.sumOf { it.samples().size / 2 })
        assertFalse(model.preferences.serverConverts)
    }

    @Test
    fun downloadsPlayWithoutTheServer() = run {
        val model = signedIn()
        model.download(model.library.albums.first())
        until("download") { model.downloads.isDownloaded(model.library.albums.first()) }
        assertNotNull(model.covers.load("c1", CoverDetail.Thumbnail))
        server.close()
        model.findServer()
        assertTrue(model.isOffline)
        assertEquals(listOf("al1"), model.visibleAlbums.map { it.id })
        assertEquals(DownloadState.Done, model.downloads.state("s1"))
        model.play(model.songs(model.visibleAlbums.first()))
        until("end") { !model.player.isPlaying }
        assertEquals(2 * 88_211, outputs.single().samples().size / 2)
        model.downloads.remove(model.visibleAlbums.first())
        assertTrue(model.visibleAlbums.isEmpty())
        until("files are gone") { File(folder, "data/downloads").list().orEmpty().isEmpty() }
    }

    @Test
    fun downloadsTellHowFarTheyAreAndCanBeCancelled() = run {
        val model = signedIn()
        val album = model.library.albums.first()
        assertNull(model.downloads.work)
        server.songTime = 1_000
        model.download(model.library.album("al1").songs.take(1))
        until("the first song") { "s1" in model.downloads.index }
        assertNull(model.downloads.work)
        server.songTime = 20_000
        model.downloads.remove(listOf("s1"))
        model.download(album)
        until("a part") { (model.downloads.work?.progress ?: 0f) > 0.05f }
        assertEquals(2, model.downloads.work?.total)
        assertEquals(0, model.downloads.work?.arrived)
        assertTrue(model.downloads.isMoving)

        model.downloads.cancelUnfinished()
        assertNull(model.downloads.work)
        assertFalse(model.downloads.isMoving || model.downloads.isCutOff)
        assertTrue(model.downloads.failed.isEmpty() && model.downloads.index.pinnedAlbums.isEmpty())
        model.syncNow()
        assertNull(model.downloads.work, "They do not come back on their own")
    }

    @Test
    fun aCancelledDownloadKeepsWhatHasArrived() = run {
        val model = signedIn()
        model.download(model.library.album("al1").songs.take(1))
        until("the first song") { "s1" in model.downloads.index }
        server.songTime = 20_000
        model.download(model.library.albums.first())
        until("a part") { (model.downloads.work?.progress ?: 0f) > 0.05f }
        model.downloads.cancelUnfinished()
        assertEquals(setOf("s1"), model.downloads.index.songs.keys)
        assertEquals(DownloadState.None, model.downloads.state("s2"))
    }

    @Test
    fun downloadsGoOnWhenTheServerIsBack() = run {
        val model = signedIn()
        val album = model.library.albums.first()
        server.songTime = 20_000
        model.download(album)
        until("a part") { (model.downloads.work?.progress ?: 0f) > 0.05f }
        server.close()
        until("the end of the connection") { model.downloads.isCutOff && model.downloads.work == null }
        assertEquals(DownloadState.Failed, model.downloads.state("s1"))

        // Another start of the app, as after a restart of the phone.
        val again = model()
        again.start()
        assertTrue(again.downloads.isCutOff || again.downloads.work != null)
        server = newServer(server.port)
        again.findServer()
        until("download") { again.downloads.isDownloaded(album) }
        assertFalse(again.downloads.isCutOff)
        assertTrue(File(folder, "data/downloads").list().orEmpty().none { it.endsWith(".part") })
    }

    @Test
    fun heartsTouchedOfflineArriveLater() = run {
        val model = signedIn()
        val songs = model.library.album("al1").songs
        model.change { it.copy(isOffline = true) }
        model.library.toggleStar(songs[1])
        assertEquals(listOf("s2", "s1"), model.library.starred.map { it.id })
        delay(200)
        assertEquals(listOf("s1"), server.starred)
        model.change { it.copy(isOffline = false) }
        until("heart") { server.starred == listOf("s1", "s2") }
        until("sync") { !model.isSyncing }
        assertEquals(listOf("s2", "s1"), model.library.starred.map { it.id })
    }

    @Test
    fun favoritesAreDownloadedAndLeaveWithTheirHeart() = run {
        val model = signedIn()
        model.setDownloadsFavorites(true)
        until("download") { "s1" in model.downloads.index }
        model.library.toggleStar(model.library.starred.first())
        // A sync that overtakes the heart leaves the song for the next one.
        until("heart") { server.starred.isEmpty() }
        repeat(50) {
            if ("s1" in model.downloads.index) model.syncNow()
            delay(20)
        }
        assertTrue("s1" !in model.downloads.index)
        assertNull(model.downloads.file(model.library.album("al1").songs.first()))
    }

    @Test
    fun signingOutLeavesNothing() = run {
        val model = signedIn()
        model.download(model.library.albums.first())
        until("download") { model.downloads.isDownloaded(model.library.albums.first()) }
        model.signOut()
        assertEquals(Phase.SignedOut, model.phase)
        assertTrue(model.library.albums.isEmpty() && model.visiblePlaylists.size == 1)
        assertNull(PrivateFile(File(folder, "data/account.json")).read())
        until("files are gone") { File(folder, "data/downloads").list().orEmpty().isEmpty() }
    }
}
