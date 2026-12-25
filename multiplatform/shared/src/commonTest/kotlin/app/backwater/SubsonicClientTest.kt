package app.backwater

import app.backwater.core.AlbumListKind
import app.backwater.core.HttpAnswer
import app.backwater.core.HttpTransport
import app.backwater.core.Song
import app.backwater.core.StreamQuality
import app.backwater.core.SubsonicClient
import app.backwater.core.SubsonicCredentials
import app.backwater.core.SubsonicError
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

private class StubTransport : HttpTransport {
    val answers = mutableMapOf<String, HttpAnswer>()
    val requests = mutableListOf<String>()

    fun stub(endpoint: String, json: String, status: Int = 200) {
        answers[endpoint] = HttpAnswer(status, json.encodeToByteArray())
    }

    override suspend fun get(url: String, timeoutSeconds: Int): HttpAnswer {
        requests += url
        return answers[url.substringBefore('?').substringAfterLast('/')] ?: HttpAnswer(404, ByteArray(0))
    }

    fun query(index: Int = 0): Map<String, List<String>> = queryOf(requests[index])
}

private fun queryOf(url: String): Map<String, List<String>> =
    url.substringAfter('?').split('&').groupBy({ it.substringBefore('=') }, { it.substringAfter('=') })

private fun ok(body: String = "") =
    """{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.65.0","openSubsonic":true${if (body.isEmpty()) "" else ","}$body}}"""

class SubsonicClientTest {
    private val transport = StubTransport()
    private val client = SubsonicClient("https://music.example.org", SubsonicCredentials.of("listener", "sesame", "c19b2d"), transport)

    @Test fun tokenIsSaltedAndNeverPrinted() {
        val credentials = SubsonicCredentials.of("listener", "sesame", "c19b2d")
        assertEquals("26719a1196d2a940705a59634eb18eab", credentials.token)
        assertEquals(12, SubsonicCredentials.randomSalt().length)
        assertFalse(credentials.token in credentials.toString())
    }

    @Test fun completesServerAddresses() {
        assertEquals("https://music.example.org", SubsonicClient.normalizedBaseUrl(" music.example.org/ "))
        assertEquals("http://192.168.1.20:4533", SubsonicClient.normalizedBaseUrl("192.168.1.20:4533", "http"))
        assertEquals("http://192.168.1.20:4533", SubsonicClient.normalizedBaseUrl("http://192.168.1.20:4533/rest"))
        assertEquals("https://example.org/music", SubsonicClient.normalizedBaseUrl("https://example.org/music/app"))
        for (wrong in listOf("ftp://example.org", "   ", "https://", "https://a b", "https://user@example.org")) assertNull(SubsonicClient.normalizedBaseUrl(wrong), wrong)
    }

    @Test fun requestsAreSignedWithoutThePassword() = runTest {
        transport.stub("ping", ok())
        val info = client.ping()
        assertEquals("0.65.0", info.serverVersion)
        assertTrue(info.openSubsonic)
        val query = transport.query()
        assertEquals(listOf("listener"), query["u"])
        assertEquals(listOf("26719a1196d2a940705a59634eb18eab"), query["t"])
        assertNull(query["p"])
        assertTrue(transport.requests[0].startsWith("https://music.example.org/rest/ping?"))
        assertTrue(client.url("search3", "query" to "a+b c").endsWith("query=a%2Bb%20c"))
    }

    @Test fun tellsErrorsApart() = runTest {
        transport.stub("ping", """{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":40,"message":"Wrong username or password"}}}""")
        assertFailsWith<SubsonicError.WrongCredentials> { client.ping() }
        transport.stub("ping", "<html>Not here</html>")
        assertFailsWith<SubsonicError.NotSubsonic> { client.ping() }
        transport.stub("ping", "", status = 502)
        assertEquals(502, assertFailsWith<SubsonicError.Http> { client.ping() }.status)
    }

    @Test fun readsArtistsAcrossIndexes() = runTest {
        transport.stub("getArtists", ok(""""artists":{"ignoredArticles":"The","index":[{"name":"A","artist":[{"id":"a1","name":"Ardesia","albumCount":3}]},{"name":"B"},{"name":"M","artist":[{"id":"m1","name":"Mgiełka"}]}]}"""))
        assertEquals(listOf("Ardesia", "Mgiełka"), client.artists().map { it.name })
    }

    @Test fun readsAnAlbumWithSongsAndExactDates() = runTest {
        transport.stub("getAlbum", ok(""""album":{"id":"al1","name":"Kelp","artistId":"a1","created":"2024-03-10T02:19:35.784818075Z","year":2016,"song":[{"id":"s1","title":"Kelp","track":1,"size":61234567,"starred":"2025-01-02T10:00:00Z","replayGain":{"trackGain":-9.41}},{"id":"s2","title":"Estuary","suffix":"opus","artist":null}]}"""))
        val detail = client.album("al1")
        assertEquals("Kelp", detail.album.name)
        assertNotNull(detail.album.created)
        assertEquals(listOf("Kelp", "Estuary"), detail.songs.map { it.title })
        assertEquals(61_234_567, detail.songs[0].size)
        assertEquals(-9.41, detail.songs[0].replayGain?.trackGain)
        assertEquals(listOf("al1"), transport.query()["id"])
    }

    @Test fun readsEveryPageOfAlbums() = runTest {
        transport.stub("getAlbumList2", ok(""""albumList2":{}"""))
        assertTrue(client.albums(AlbumListKind.Newest, 20, 40).isEmpty())
        assertEquals(listOf("40"), transport.query()["offset"])
        val paging = HttpTransport { url, _ ->
            val query = queryOf(url)
            val from = query.getValue("offset").single().toInt()
            val albums = (from until minOf(from + query.getValue("size").single().toInt(), 5)).joinToString(",") { """{"id":"$it","title":"Album $it"}""" }
            HttpAnswer(200, ok(""""albumList2":{"album":[$albums]}""").encodeToByteArray())
        }
        val albums = SubsonicClient("https://music.example.org", client.credentials, paging).allAlbums(pageSize = 2)
        assertEquals(listOf("Album 0", "Album 1", "Album 2", "Album 3", "Album 4"), albums.map { it.name })
    }

    @Test fun playlistsAndHeartsUseTheRightParameters() = runTest {
        for (endpoint in listOf("updatePlaylist", "star", "unstar")) transport.stub(endpoint, ok())
        transport.stub("createPlaylist", ok(""""playlist":{"id":"p9","name":"Notte","public":false,"entry":[{"id":"s1"}]}"""))
        client.updatePlaylist("p1", "Viaggio", adding = listOf("s3", "s4"), removingIndexes = listOf(0, 2))
        assertEquals(listOf("s3", "s4"), transport.query(0)["songIdToAdd"])
        assertEquals(listOf("0", "2"), transport.query(0)["songIndexToRemove"])
        assertEquals("p9", client.createPlaylist("Notte", listOf("s1", "s2"))?.id)
        assertEquals(listOf("s1", "s2"), transport.query(1)["songId"])
        client.replacePlaylistSongs("p9", listOf("s2", "s1"))
        assertEquals(listOf("p9"), transport.query(2)["playlistId"])
        assertNull(transport.query(2)["name"])
        client.setStarred(true, "s1")
        client.setStarred(false, "s1")
        assertEquals(listOf("star", "unstar"), transport.requests.takeLast(2).map { it.substringBefore('?').substringAfterLast('/') })
    }

    @Test fun originalsAreSentAsTheyAre() {
        val flac = Song("s1", suffix = "flac")
        val wma = Song("s2", suffix = "wma")
        fun query(song: Song, quality: StreamQuality) = queryOf(client.streamUrl(song, quality))
        assertEquals(listOf("raw"), query(flac, StreamQuality.Original)["format"])
        assertNull(query(flac, StreamQuality.Original)["maxBitRate"])
        assertEquals(listOf("320"), query(wma, StreamQuality.Original)["maxBitRate"])
        assertEquals(listOf("192"), query(flac, StreamQuality.Medium)["maxBitRate"])
        assertEquals(listOf("mp3"), query(flac, StreamQuality.Medium)["format"])
        assertEquals(listOf("flac", "mp3", "mp3"), listOf(client.fileExtension(flac, StreamQuality.Original), client.fileExtension(wma, StreamQuality.Original), client.fileExtension(flac, StreamQuality.Low)))
    }

    @Test fun lyricsPreferTheTimedVersion() = runTest {
        transport.stub("getLyricsBySongId", ok(""""lyricsList":{"structuredLyrics":[{"lang":"eng","synced":false,"line":[{"value":"plain one"}]},{"lang":"eng","synced":true,"offset":-500,"line":[{"start":1000,"value":"first"},{"start":4500,"value":"second"}]}]}"""))
        val lyrics = assertNotNull(client.lyrics("s1"))
        assertTrue(lyrics.isSynced)
        assertEquals(listOf<Double?>(0.5, 4.0), lyrics.lines.map { it.start })
        transport.stub("getLyricsBySongId", ok(""""lyricsList":{"structuredLyrics":[{"lang":"ita","synced":false,"line":[{"value":"[00:01.00]uno"},{"value":"[00:02.00]due"}]}]}"""))
        assertEquals(listOf<Double?>(1.0, 2.0), client.lyrics("s1")?.lines?.map { it.start })
        transport.stub("getLyricsBySongId", ok(""""lyricsList":{}"""))
        assertNull(client.lyrics("s1"))
    }

    @Test fun readsTheQueueOfAnotherDevice() = runTest {
        transport.stub("getPlayQueue", ok(""""playQueue":{"current":"s2","position":83500,"changed":"2026-12-20T10:00:00Z","changedBy":"Backwater","entry":[{"id":"s1"},{"id":"s2"}]}"""))
        val queue = assertNotNull(client.playQueue())
        assertEquals("s2" to 83.5, queue.currentId to queue.position)
        transport.stub("getPlayQueue", ok())
        assertNull(client.playQueue())
    }
}
