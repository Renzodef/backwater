package app.backwater

import java.io.IOException
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.security.MessageDigest
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.concurrent.thread

/**
 * A small music server with two short songs, for a user called "listener".
 * It needs nothing but Java, so the tests on a phone use it as well.
 */
class FakeServer(port: Int = 0, private val file: (name: String) -> ByteArray) : AutoCloseable {
    private val socket = ServerSocket(port, 50, InetAddress.getByName("127.0.0.1"))

    val requests = ConcurrentLinkedQueue<String>()
    @Volatile var password = "secret"
    @Volatile var starred = listOf("s1")
    @Volatile var converts = true
    /** Whether the files say which recording they are. */
    @Volatile var isTagged = true
    /** The words of every song. A line without a time makes all of them plain text. */
    @Volatile var lyrics: List<Pair<Int?, String>> = listOf(0 to "The harbour keeps its breath")
    /** How long the server thinks about the words, in milliseconds. */
    @Volatile var lyricsDelay = 0L
    @Volatile var hasLyricsFailure = false
    /** The pause between the head of an answer and its content, in milliseconds. A server that converts a song makes one. */
    @Volatile var bodyDelay = 0L
    /** How long a whole song takes to arrive, in milliseconds. */
    @Volatile var songTime = 0L
    val port: Int = socket.localPort
    val address: String get() = "http://127.0.0.1:$port"

    init {
        thread(isDaemon = true, name = "Server") {
            while (!socket.isClosed) {
                val caller = try {
                    socket.accept()
                } catch (_: IOException) {
                    break
                }
                thread(isDaemon = true) {
                    try {
                        caller.use(::serve)
                    } catch (_: IOException) {
                        // The caller has left.
                    }
                }
            }
        }
    }

    private class Exchange(val target: String, val headers: Map<String, String>, val output: OutputStream)

    private fun serve(caller: Socket) {
        val lines = caller.getInputStream().bufferedReader(Charsets.ISO_8859_1)
        val target = lines.readLine()?.split(' ')?.getOrNull(1) ?: return
        val headers = generateSequence { lines.readLine()?.takeIf { it.isNotEmpty() } }.associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        val output = caller.getOutputStream().buffered()
        answer(Exchange(target, headers, output))
        output.flush()
    }

    private fun song(id: String): String {
        val (title, name) = if (id == "s1") "First half" to "a.flac" else "Second half" to "b.flac"
        val tag = if (isTagged) ""","musicBrainzId":"00000000-0000-4000-8000-00000000000${id.last()}"""" else ""
        val heart = if (id in starred) ""","starred":"2026-01-0${id.last()}T10:00:00Z"""" else ""
        return """{"id":"$id","title":"$title","album":"Two Halves","albumId":"al1","artist":"Marea Bassa","artistId":"ar1","track":${id.last()},"coverArt":"c1",
            "duration":2,"suffix":"flac","bitRate":900,"size":${file("audio/$name").size},"replayGain":{"trackGain":-6.0,"trackPeak":0.9}$tag$heart}"""
    }

    private val album = """"id":"al1","name":"Two Halves","artist":"Marea Bassa","artistId":"ar1","songCount":2,"duration":4,"created":"2026-01-01T10:00:00Z","coverArt":"c1","genre":"Folk""""

    private fun answer(exchange: Exchange) {
        val endpoint = exchange.target.substringBefore('?').substringAfterLast('/')
        val query = exchange.target.substringAfter('?', "").split('&').map { it.substringBefore('=') to URLDecoder.decode(it.substringAfter('=', ""), "UTF-8") }
        fun value(name: String) = query.firstOrNull { it.first == name }?.second.orEmpty()
        requests += endpoint + query.filter { it.first !in setOf("u", "t", "s", "v", "c", "f") }.joinToString("") { " ${it.first}=${it.second}" }
        val token = MessageDigest.getInstance("MD5").digest((password + value("s")).toByteArray()).joinToString("") { "%02x".format(it) }
        if (value("t") != token) return json(exchange, """"error":{"code":40,"message":"Wrong username or password"}""", "failed")
        val known = when (endpoint) {
            "getAlbum" -> "al1"
            "getArtist" -> "ar1"
            "getPlaylist" -> "p1"
            else -> null
        }
        // No answer at all, so that the app shows what it has itself.
        if (known != null && value("id") != known) return
        when (endpoint) {
            "getArtists" -> json(exchange, """"artists":{"index":[{"name":"M","artist":[{"id":"ar1","name":"Marea Bassa","albumCount":1}]}]}""")
            "getAlbumList2" -> json(exchange, """"albumList2":{"album":[${if (value("offset").ifEmpty { "0" } == "0") "{$album}" else ""}]}""")
            "getArtist" -> json(exchange, """"artist":{"id":"ar1","name":"Marea Bassa","albumCount":1,"album":[{$album}]}""")
            "getSongsByGenre" -> json(exchange, """"songsByGenre":{"song":[${song("s1")},${song("s2")}]}""")
            "search3" -> {
                val words = value("query").lowercase().split(' ')
                val songs = listOf("s1" to "first half marea bassa", "s2" to "second half marea bassa").filter { (_, text) -> words.all { it in text } }
                json(exchange, """"searchResult3":{"song":[${songs.joinToString(",") { song(it.first) }}]}""")
            }
            "getAlbum" -> json(exchange, """"album":{$album,"song":[${song("s1")},${song("s2")}]}""")
            "getStarred2" -> json(exchange, """"starred2":{"song":[${starred.joinToString(",", transform = ::song)}]}""")
            "star", "unstar" -> {
                val id = value("id")
                starred = if (endpoint == "star") starred + id else starred - id
                json(exchange, "")
            }
            "getPlaylists" -> json(exchange, """"playlists":{"playlist":[{"id":"p1","name":"Per lavorare","songCount":2,"duration":4}]}""")
            "getPlaylist" -> json(exchange, """"playlist":{"id":"p1","name":"Per lavorare","songCount":2,"duration":4,"entry":[${song("s2")},${song("s1")}]}""")
            "getRandomSongs" -> json(exchange, """"randomSongs":{"song":[${song("s1")}]}""")
            "getLyricsBySongId" -> {
                val lines = lyrics
                Thread.sleep(lyricsDelay)
                when {
                    hasLyricsFailure -> json(exchange, """"error":{"code":0,"message":"Something is broken"}""", "failed")
                    lines.isEmpty() -> json(exchange, """"lyricsList":{}""")
                    else -> {
                        val body = lines.joinToString(",") { (start, text) -> if (start == null) """{"value":"$text"}""" else """{"start":$start,"value":"$text"}""" }
                        json(exchange, """"lyricsList":{"structuredLyrics":[{"lang":"en","synced":${lines.all { it.first != null }},"line":[$body]}]}""")
                    }
                }
            }
            "stream" -> stream(exchange, value("id"), value("format") != "raw")
            "getCoverArt" -> send(exchange, "image/png", file("cover.png"))
            else -> json(exchange, "")
        }
    }

    private fun stream(exchange: Exchange, id: String, isConverted: Boolean) {
        if (isConverted && !converts) return json(exchange, """"error":{"code":0,"message":"ffmpeg not found"}""", "failed")
        val body = file("audio/" + (if (id == "s1") "a" else "b") + if (isConverted) ".mp3" else ".flac")
        // A converted song has no length, because the server does not know it yet.
        if (isConverted) send(exchange, "audio/mpeg", body, hasLength = false) else send(exchange, "audio/flac", body, hasRanges = true)
    }

    private fun json(exchange: Exchange, body: String, status: String = "ok") = send(
        exchange, "application/json",
        """{"subsonic-response":{"status":"$status","version":"1.16.1","type":"navidrome","serverVersion":"0.65.0","openSubsonic":true${if (body.isEmpty()) "" else ",$body"}}}""".toByteArray(),
    )

    private fun send(exchange: Exchange, type: String, body: ByteArray, hasRanges: Boolean = false, hasLength: Boolean = true) {
        val from = exchange.headers["range"]?.removePrefix("bytes=")?.substringBefore('-')?.toIntOrNull()?.takeIf { hasRanges && it < body.size }
        val head = buildString {
            append(if (from == null) "HTTP/1.1 200 OK\r\n" else "HTTP/1.1 206 Partial Content\r\n")
            append("Content-Type: $type\r\nConnection: close\r\n")
            if (hasRanges) append("Accept-Ranges: bytes\r\n")
            if (from != null) append("Content-Range: bytes $from-${body.size - 1}/${body.size}\r\n")
            if (hasLength) append("Content-Length: ${body.size - (from ?: 0)}\r\n")
            append("\r\n")
        }
        exchange.output.write(head.toByteArray(Charsets.ISO_8859_1))
        if (bodyDelay > 0) {
            exchange.output.flush()
            Thread.sleep(bodyDelay)
        }
        val time = if (type.startsWith("audio/")) songTime else 0L
        val pieces = if (time > 0) 40 else 1
        val rest = body.size - (from ?: 0)
        for (piece in 0 until pieces) {
            // A server that stops leaves the caller with a part of the file.
            if (time > 0 && socket.isClosed) return
            val start = rest * piece / pieces
            exchange.output.write(body, (from ?: 0) + start, rest * (piece + 1) / pieces - start)
            if (time > 0) {
                exchange.output.flush()
                Thread.sleep(time / pieces)
            }
        }
    }

    override fun close() = socket.close()
}
