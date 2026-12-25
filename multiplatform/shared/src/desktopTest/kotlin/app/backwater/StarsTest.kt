package app.backwater

import app.backwater.app.AlbumStars
import app.backwater.app.AppModel
import app.backwater.app.DesktopPlatform
import app.backwater.app.OkHttpTransport
import app.backwater.app.httpClient
import app.backwater.core.Album
import app.backwater.core.HttpAnswer
import app.backwater.core.HttpQuestion
import app.backwater.core.HttpTransport
import app.backwater.core.ListenBrainz
import app.backwater.core.Song
import app.backwater.core.SubsonicError
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.nio.file.Files
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** What the app does with the numbers of ListenBrainz: when it asks, what it keeps, and what it says when there is no star. */
class StarsTest {
    /** Counts what is asked and makes one song the popular one. */
    private class Listens : HttpTransport {
        var calls = 0
        var isDown = false
        var areNamesDown = false
        var isUnplayed = false
        var isUnknown = false
        var popular = "2"

        override suspend fun get(url: String, timeoutSeconds: Int) = error("Only questions")

        override suspend fun ask(question: HttpQuestion): HttpAnswer {
            calls++
            if (isDown) throw SubsonicError.Unreachable("")
            // MusicBrainz knows nothing either.
            val asked = question.json?.let(Json::parseToJsonElement) ?: return HttpAnswer(200, """{"recordings":[]}""".encodeToByteArray())
            val rows = if (asked is JsonArray) {
                if (areNamesDown) throw SubsonicError.Unreachable("")
                if (isUnknown) emptyList() else asked.mapIndexed { index, row -> """{"index":$index,"recording_mbid":"${id(number(row.jsonObject.getValue("recording_name").jsonPrimitive.content))}"}""" }
            } else {
                asked.jsonObject.getValue("recording_mbids").jsonArray.map { it.jsonPrimitive.content }
                    .map { """{"recording_mbid":"$it","total_listen_count":${if (isUnplayed) 0 else if (it.endsWith(popular)) 5000 else 1000}}""" }
            }
            return HttpAnswer(200, "[${rows.joinToString(",")}]".encodeToByteArray())
        }

        private fun number(title: String) = when (title) {
            "First half" -> 1
            "Second half" -> 2
            else -> title.last().digitToInt()
        }
    }

    private val folder = Files.createTempDirectory("backwater").toFile()
    private val thread = Executors.newSingleThreadExecutor { Thread(it, "Main").apply { isDaemon = true } }.asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + thread)
    private val server = FakeServer { File("src/desktopTest/resources", it).readBytes() }
    private val listens = Listens()
    private val songs = (1..6).map { Song("s$it", "Song $it", musicBrainzId = id(it)) }
    private val untagged = songs.map { it.copy(musicBrainzId = "") }

    private fun model() = AppModel(
        DesktopPlatform("test", scope, File(folder, "data"), File(folder, "cache")) { rate -> MemoryOutput(rate) }, scope,
        listenBrainz = ListenBrainz("test", listens, Duration.ZERO),
    )

    private fun album(id: String) = Album(id, "Album $id", artist = "Artist")

    private fun AppModel.turnOn(value: Boolean = true) = change { it.copy(showsPopularSongs = value) }

    private fun stars(vararg ids: String) = AlbumStars.Songs(ids.toSet())

    private fun missing(reason: AlbumStars.Reason) = AlbumStars.Missing(reason)

    private fun run(body: suspend () -> Unit) = runBlocking { withContext(thread) { withTimeout(60_000) { body() } } }

    private suspend fun until(what: String, condition: suspend () -> Boolean) {
        repeat(1500) {
            if (condition()) return
            delay(10)
        }
        error("Did not happen: $what")
    }

    @AfterTest
    fun cleanUp() {
        scope.cancel()
        server.close()
        folder.deleteRecursively()
    }

    @Test
    fun asksNobodyUntilItIsTurnedOn() = run {
        val model = model()
        assertFalse(model.preferences.showsPopularSongs)
        assertNull(model.popularSongs(songs, album("a")))
        assertEquals(0, listens.calls)
        model.turnOn()
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
        assertEquals(1, listens.calls)
        model.turnOn(false)
        assertNull(model.popularSongs(songs, album("a")))
    }

    @Test
    fun remembersTheAnswerAlsoOffline() = run {
        model().also { it.turnOn() }.popularSongs(songs, album("a"))
        // The app was closed and opened again.
        val second = model()
        second.turnOn()
        assertEquals(stars("s2"), second.popularSongs(songs, album("a")))
        assertEquals(1, listens.calls)
        second.change { it.copy(isOffline = true) }
        assertEquals(stars("s2"), second.popularSongs(songs, album("a")))
        assertEquals(missing(AlbumStars.Reason.Offline), second.popularSongs(songs, album("b")))
        assertEquals(1, listens.calls)
    }

    @Test
    fun saysWhenNobodyAnswers() = run {
        val model = model()
        listens.isDown = true
        model.turnOn()
        assertEquals(missing(AlbumStars.Reason.Unanswered), model.popularSongs(songs, album("a")))
        // Without a connection that is no surprise.
        model.change { it.copy(isOffline = true) }
        assertEquals(missing(AlbumStars.Reason.Offline), model.popularSongs(songs, album("a")))
        model.change { it.copy(isOffline = false) }
        listens.isDown = false
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
    }

    @Test
    fun looksAgainAtEachVisitWhileThereAreNone() = run {
        val model = model()
        model.turnOn()
        listens.isUnplayed = true
        assertEquals(missing(AlbumStars.Reason.TooFewPlays), model.popularSongs(songs, album("a")))
        assertEquals(missing(AlbumStars.Reason.TooFewPlays), model.popularSongs(songs, album("a")))
        assertEquals(2, listens.calls)
        listens.isDown = true
        assertEquals(missing(AlbumStars.Reason.Unanswered), model.popularSongs(songs, album("a")))
        model.change { it.copy(isOffline = true) }
        assertEquals(missing(AlbumStars.Reason.TooFewPlays), model.popularSongs(songs, album("a")))
        assertEquals(3, listens.calls)
        model.change { it.copy(isOffline = false) }
        listens.isDown = false
        listens.isUnplayed = false
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
        assertEquals(4, listens.calls)
    }

    @Test
    fun recalculatesWhenAsked() = run {
        val model = model()
        model.turnOn()
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
        listens.popular = "4"
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
        // Without an answer the caller is told, and the stars from before stay.
        listens.isDown = true
        assertEquals(missing(AlbumStars.Reason.Unanswered), model.popularSongs(songs, album("a"), recalculating = true))
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
        listens.isDown = false
        assertEquals(stars("s4"), model.popularSongs(songs, album("a"), recalculating = true))
        assertEquals(stars("s4"), model.popularSongs(songs, album("a")))
        assertEquals(3, listens.calls)
    }

    @Test
    fun asksAgainWhenTheTagsChange() = run {
        val model = model()
        model.turnOn()
        assertEquals(stars("s2"), model.popularSongs(songs, album("a")))
        val changed = listOf(songs.first().copy(musicBrainzId = id(12))) + songs.drop(1)
        assertEquals(stars("s1", "s2"), model.popularSongs(changed, album("a")))
        assertEquals(2, listens.calls)
    }

    @Test
    fun findsAlbumsWithoutTagsByName() = run {
        val model = model()
        model.turnOn()
        assertEquals(stars("s2"), model.popularSongs(untagged, album("a")))
        assertEquals(2, listens.calls)
        assertEquals(stars("s2"), model.popularSongs(untagged, album("a")))
        assertEquals(2, listens.calls)
        // Nothing to look for without an artist, but a short record will do.
        assertEquals(missing(AlbumStars.Reason.Unrecognized), model.popularSongs(untagged, Album("b", "Album b")))
        assertEquals(2, listens.calls)
        assertEquals(stars("s2"), model.popularSongs(untagged.take(3), album("c")))
        assertEquals(4, listens.calls)
    }

    @Test
    fun saysWhenTheSongsAreNotRecognized() = run {
        val model = model()
        model.turnOn()
        listens.isUnknown = true
        assertEquals(missing(AlbumStars.Reason.Unrecognized), model.popularSongs(untagged, album("a")))
        assertTrue(model.library.keepListens(untagged, album("a")))
        assertTrue(model.library.hasKeptListens("a"))
        listens.isUnknown = false
        assertEquals(stars("s2"), model.popularSongs(untagged, album("a")))
    }

    @Test
    fun looksOnceAtADownloadThatCannotBeCompared() = run {
        val library = model().library
        assertTrue(library.keepListens(untagged, Album("a", "Album a")))
        assertTrue(library.hasKeptListens("a"))
        assertEquals(0, listens.calls)
    }

    private suspend fun signedIn() = model().also {
        it.start()
        it.signIn("", server.address, "listener", "secret")
        until("sync") { it.library.albums.isNotEmpty() && !it.isSyncing }
    }

    private suspend fun download(model: AppModel) {
        model.download(model.library.albums.single())
        until("download") { model.downloads.index.songs.size == 2 }
    }

    /** What an album shows on a plane, after the system or the user has emptied the caches. */
    private suspend fun starsWithoutConnection(model: AppModel): AlbumStars? {
        model.clearLibraryData()
        model.change { it.copy(isOffline = true) }
        return model.popularSongs(model.downloads.index.albumSongs("al1"), Album("al1", "Two Halves", artist = "Marea Bassa"))
    }

    @Test
    fun comeWithADownloadedAlbum() = run {
        val model = signedIn()
        model.turnOn()
        download(model)
        until("answer") { listens.calls == 1 }
        until("copy") { model.library.hasKeptListens("al1") }
        assertEquals(stars("s2"), starsWithoutConnection(model))
        assertEquals(1, listens.calls)
        model.removeAllDownloads()
        until("removal") { !model.library.hasKeptListens("al1") }
    }

    @Test
    fun comeForEarlierDownloadsWhenTurnedOn() = run {
        server.isTagged = false
        val model = signedIn()
        download(model)
        model.keepPopularSongs()
        assertEquals(0, listens.calls)
        model.turnOn()
        until("names and numbers") { listens.calls == 2 && !model.isKeepingPopularSongs }
        val asked = server.requests.count { it.startsWith("getAlbum ") }
        model.keepPopularSongs()
        assertEquals(2, listens.calls)
        assertEquals(asked, server.requests.count { it.startsWith("getAlbum ") })
        assertEquals(stars("s2"), starsWithoutConnection(model))
    }

    @Test
    fun comeWithTheNextSyncWhenNobodyAnswered() = run {
        val model = signedIn()
        model.turnOn()
        listens.isDown = true
        download(model)
        until("question") { listens.calls > 0 && !model.isKeepingPopularSongs }
        assertFalse(model.library.hasKeptListens("al1"))
        listens.isDown = false
        val before = listens.calls
        model.sync()
        until("answer") { listens.calls == before + 1 && !model.isKeepingPopularSongs }
        assertEquals(stars("s2"), starsWithoutConnection(model))
    }

    /** What really goes over the line: the name of the app, the question, and nothing about the user or the server. */
    @Test
    fun theQuestionSaysNothingAboutTheUser() = run {
        val socket = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        var heard = ""
        thread(isDaemon = true) {
            socket.accept().use { caller ->
                val buffer = ByteArray(4096)
                while ("}" !in heard) heard += String(buffer, 0, caller.getInputStream().read(buffer))
                caller.getOutputStream().write("HTTP/1.1 429 Slow\r\nX-RateLimit-Reset-In: 7\r\nSet-Cookie: a=b\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
            }
        }
        val question = HttpQuestion("http://127.0.0.1:${socket.localPort}/ask", """{"a":1}""", mapOf("User-Agent" to "Backwater/1 ( https://example.org )"))
        val answer = OkHttpTransport(httpClient("9")).ask(question)
        socket.close()
        assertEquals(429, answer.status)
        assertEquals("7", answer.headers["x-ratelimit-reset-in"])
        val (head, body) = heard.split("\r\n\r\n")
        assertEquals("""{"a":1}""", body)
        val names = head.lines().drop(1).associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        assertEquals(setOf("user-agent", "content-type", "content-length", "host", "connection", "accept-encoding"), names.keys)
        assertEquals("Backwater/1 ( https://example.org )", names["user-agent"])
        assertEquals("application/json", names["content-type"])
    }

    private companion object {
        fun id(number: Int) = "00000000-0000-4000-8000-" + number.toString().padStart(12, '0')
    }
}
