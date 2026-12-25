package app.backwater.core

import kotlin.random.Random
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okio.ByteString.Companion.encodeUtf8

/** The names of the [headers] are in small letters. */
class HttpAnswer(val status: Int, val body: ByteArray, val contentType: String? = null, val headers: Map<String, String> = emptyMap())

/** For a service that is not the music server. With [json] it is a POST. */
class HttpQuestion(val url: String, val json: String? = null, val headers: Map<String, String> = emptyMap())

/** Asks a server for something small. Throws [SubsonicError.Unreachable] when there is no answer. */
fun interface HttpTransport {
    suspend fun get(url: String, timeoutSeconds: Int): HttpAnswer

    suspend fun ask(question: HttpQuestion): HttpAnswer = throw SubsonicError.Unreachable("")
}

sealed class SubsonicError(message: String) : Exception(message) {
    class InvalidServerUrl : SubsonicError("The server address is not valid.")
    class Unreachable(val reason: String) : SubsonicError(reason)
    class Http(val status: Int) : SubsonicError("HTTP $status")
    class NotSubsonic : SubsonicError("Not a Subsonic server")
    class WrongCredentials : SubsonicError("Wrong username or password.")
    class NotAuthorized : SubsonicError("Not authorized")
    class NotFound : SubsonicError("Not found")
    class Server(val code: Int, message: String) : SubsonicError(message)

    companion object {
        fun of(code: Int, message: String): SubsonicError = when (code) {
            40, 41, 44 -> WrongCredentials()
            50 -> NotAuthorized()
            70 -> NotFound()
            else -> Server(code, message)
        }
    }
}

/** What signs a request. The password itself is never kept. */
@Serializable
data class SubsonicCredentials(val username: String, val token: String, val salt: String) {
    // Never the token, not even in a log.
    override fun toString() = "SubsonicCredentials($username)"

    companion object {
        fun of(username: String, password: String, salt: String = randomSalt()) =
            SubsonicCredentials(username, (password + salt).encodeUtf8().md5().hex(), salt)

        fun randomSalt(): String = (0 until 12).joinToString("") { Random.nextInt(16).toString(16) }
    }
}

class SubsonicClient(
    val baseUrl: String,
    val credentials: SubsonicCredentials,
    private val transport: HttpTransport,
    /** The files this device can play as they are. Everything else is converted by the server. */
    val nativeSuffixes: Set<String> = commonSuffixes,
    val clientName: String = "Backwater",
) {
    fun url(endpoint: String, vararg query: Pair<String, String>): String = url(endpoint, query.asList())

    fun url(endpoint: String, query: List<Pair<String, String>>): String {
        val all = listOf(
            "u" to credentials.username, "t" to credentials.token, "s" to credentials.salt,
            "v" to API_VERSION, "c" to clientName, "f" to "json",
        ) + query
        return "$baseUrl/rest/$endpoint?" + all.joinToString("&") { (name, value) -> name + "=" + encode(value) }
    }

    private suspend fun send(endpoint: String, query: List<Pair<String, String>> = emptyList(), timeoutSeconds: Int = 30): JsonObject {
        val answer = transport.get(url(endpoint, query), timeoutSeconds)
        if (answer.status !in 200..299) throw SubsonicError.Http(answer.status)
        val response = try {
            BackwaterJson.parseToJsonElement(answer.body.decodeToString()).jsonObject["subsonic-response"]?.jsonObject
        } catch (_: SerializationException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        } ?: throw SubsonicError.NotSubsonic()
        response["error"]?.let { error ->
            val failure = error.jsonObject
            throw SubsonicError.of(failure["code"]?.jsonPrimitive?.intOrNull ?: 0, failure["message"]?.jsonPrimitive?.contentOrNull.orEmpty())
        }
        return response
    }

    private fun <Body> JsonObject.read(key: String, serializer: KSerializer<Body>): Body? = this[key]?.decode(serializer)

    private fun <Body> JsonElement.decode(serializer: KSerializer<Body>): Body = BackwaterJson.decodeFromJsonElement(serializer, this)

    private suspend fun <Body> body(endpoint: String, key: String, serializer: KSerializer<Body>, vararg query: Pair<String, String>): Body =
        send(endpoint, query.asList()).read(key, serializer) ?: throw SubsonicError.NotSubsonic()

    // System

    suspend fun ping(timeoutSeconds: Int = 15): ServerInfo {
        val response = send("ping", timeoutSeconds = timeoutSeconds)
        fun text(key: String) = response[key]?.jsonPrimitive?.contentOrNull
        return ServerInfo(text("version") ?: API_VERSION, text("type"), text("serverVersion"), response["openSubsonic"]?.jsonPrimitive?.booleanOrNull ?: false)
    }

    // Browsing

    suspend fun artists(): List<Artist> = body("getArtists", "artists", ArtistsBody.serializer()).index.flatMap { it.artist }

    suspend fun artist(id: String): ArtistDetail {
        val payload = body("getArtist", "artist", JsonObject.serializer(), "id" to id)
        return ArtistDetail(payload.decode(Artist.serializer()), payload.decode(AlbumsBody.serializer()).album)
    }

    suspend fun artistInfo(id: String): ArtistInfo {
        val info = body("getArtistInfo2", "artistInfo2", ArtistInfo.serializer(), "id" to id, "count" to "12")
        return info.copy(biography = info.biography?.withoutHtml()?.ifEmpty { null })
    }

    suspend fun album(id: String): AlbumDetail {
        val payload = body("getAlbum", "album", JsonObject.serializer(), "id" to id)
        return AlbumDetail(payload.decode(Album.serializer()), payload.decode(SongsBody.serializer()).song)
    }

    suspend fun albums(kind: AlbumListKind, size: Int = 50, offset: Int = 0): List<Album> =
        body("getAlbumList2", "albumList2", AlbumsBody.serializer(), "type" to kind.key, "size" to "$size", "offset" to "$offset").album

    suspend fun allAlbums(pageSize: Int = 500, limit: Int = 50_000): List<Album> {
        val result = mutableListOf<Album>()
        while (result.size < limit) {
            val page = albums(AlbumListKind.AlphabeticalByName, pageSize, result.size)
            result += page
            if (page.size < pageSize) break
        }
        return result
    }

    suspend fun search(text: String, artistCount: Int = 8, albumCount: Int = 12, songCount: Int = 30): SearchResults {
        val result = body(
            "search3", "searchResult3", SearchBody.serializer(), "query" to text,
            "artistCount" to "$artistCount", "albumCount" to "$albumCount", "songCount" to "$songCount",
        )
        return SearchResults(result.artist, result.album, result.song)
    }

    suspend fun randomSongs(count: Int): List<Song> = body("getRandomSongs", "randomSongs", SongsBody.serializer(), "size" to "$count").song

    suspend fun songsOfGenre(genre: String, count: Int = 200): List<Song> =
        body("getSongsByGenre", "songsByGenre", SongsBody.serializer(), "genre" to genre, "count" to "$count").song

    // Favorites

    suspend fun starredSongs(): List<Song> = body("getStarred2", "starred2", SongsBody.serializer()).song

    suspend fun setStarred(starred: Boolean, songId: String) {
        send(if (starred) "star" else "unstar", listOf("id" to songId))
    }

    // Playlists

    suspend fun playlists(): List<Playlist> = body("getPlaylists", "playlists", PlaylistsBody.serializer()).playlist

    suspend fun playlist(id: String): PlaylistDetail {
        val payload = body("getPlaylist", "playlist", JsonObject.serializer(), "id" to id)
        return PlaylistDetail(payload.decode(Playlist.serializer()), payload.decode(EntriesBody.serializer()).entry)
    }

    suspend fun createPlaylist(name: String, songIds: List<String> = emptyList()): Playlist? =
        send("createPlaylist", listOf("name" to name) + songIds.map { "songId" to it }).read("playlist", Playlist.serializer())

    suspend fun replacePlaylistSongs(id: String, songIds: List<String>) {
        send("createPlaylist", listOf("playlistId" to id) + songIds.map { "songId" to it })
    }

    suspend fun updatePlaylist(id: String, name: String? = null, adding: List<String> = emptyList(), removingIndexes: List<Int> = emptyList()) {
        send(
            "updatePlaylist",
            listOf("playlistId" to id) + listOfNotNull(name?.let { "name" to it }) +
                adding.map { "songIdToAdd" to it } + removingIndexes.map { "songIndexToRemove" to "$it" },
        )
    }

    suspend fun deletePlaylist(id: String) {
        send("deletePlaylist", listOf("id" to id))
    }

    // Lyrics

    suspend fun lyrics(songId: String): Lyrics? {
        val list = send("getLyricsBySongId", listOf("id" to songId)).read("lyricsList", LyricsBody.serializer())?.structuredLyrics.orEmpty()
        val chosen = list.firstOrNull { it.synced == true && it.line.isNotEmpty() } ?: list.firstOrNull { it.line.isNotEmpty() }
        return chosen?.let(Lyrics::of)
    }

    // What was played

    suspend fun scrobble(songId: String, submission: Boolean, atMilliseconds: Long) {
        send("scrobble", listOf("id" to songId, "submission" to "$submission", "time" to "$atMilliseconds"))
    }

    // Shared queue

    suspend fun savePlayQueue(songIds: List<String>, currentId: String, position: Double) {
        send("savePlayQueue", songIds.map { "id" to it } + listOf("current" to currentId, "position" to "${(position.coerceAtLeast(0.0) * 1000).toLong()}"))
    }

    /** Null when nothing was saved yet. */
    suspend fun playQueue(): SavedQueue? {
        val queue = send("getPlayQueue").read("playQueue", QueueBody.serializer())?.takeIf { it.entry.isNotEmpty() } ?: return null
        return SavedQueue(queue.entry, queue.current, (queue.position ?: 0.0) / 1000, queue.changed?.let(SubsonicDates::parse), queue.changedBy)
    }

    // Files

    fun needsConversion(song: Song): Boolean = song.suffix?.lowercase()?.let { it !in nativeSuffixes } ?: false

    /** True when the server has to convert the song, which needs FFmpeg there. */
    fun converts(song: Song, quality: StreamQuality): Boolean = quality.maxBitRate != null || needsConversion(song)

    /** False when the server may send the file as it is, because it is small enough already. */
    fun mustConvert(song: Song, quality: StreamQuality): Boolean =
        converts(song, quality) && (song.suffix?.lowercase() != "mp3" || (song.bitRate ?: 0) > (quality.maxBitRate ?: Int.MAX_VALUE))

    fun streamUrl(song: Song, quality: StreamQuality): String {
        val bitRate = quality.maxBitRate ?: if (needsConversion(song)) 320 else null
        return if (bitRate == null) {
            url("stream", "id" to song.id, "format" to "raw")
        } else {
            url("stream", "id" to song.id, "maxBitRate" to "$bitRate", "format" to "mp3")
        }
    }

    fun fileExtension(song: Song, quality: StreamQuality): String = if (converts(song, quality)) "mp3" else song.suffix?.lowercase() ?: "mp3"

    fun coverUrl(id: String, size: Int? = null): String = url("getCoverArt", listOf("id" to id) + listOfNotNull(size?.let { "size" to "$it" }))

    companion object {
        const val API_VERSION = "1.16.1"
        val commonSuffixes = setOf("mp3", "m4a", "aac", "flac", "wav", "mp4", "ogg", "oga", "opus")

        fun normalizedBaseUrl(text: String, defaultScheme: String = "https"): String? {
            var value = text.trim()
            if (value.isEmpty()) return null
            if (!value.contains("://")) value = "$defaultScheme://$value"
            value = value.trimEnd('/')
            for (suffix in listOf("/rest", "/app")) if (value.lowercase().endsWith(suffix)) value = value.dropLast(suffix.length)
            val scheme = value.substringBefore("://").lowercase()
            val rest = value.substringAfter("://")
            val host = rest.substringBefore('/')
            val isValid = scheme in setOf("http", "https") && host.isNotEmpty() && !host.startsWith(":") &&
                rest.none { it.isWhitespace() || it == '?' || it == '#' || it == '@' }
            return if (isValid) "$scheme://$rest" else null
        }

        private const val PLAIN = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"

        internal fun encode(value: String): String = buildString {
            for (byte in value.encodeToByteArray()) {
                val letter = (byte.toInt() and 0xff).toChar()
                if (letter in PLAIN) append(letter) else append('%').append((byte.toInt() and 0xff).toString(16).uppercase().padStart(2, '0'))
            }
        }
    }
}

private fun String.withoutHtml(): String =
    replace(Regex("<a [^>]*>.*?</a>", RegexOption.IGNORE_CASE), "").replace(Regex("<[^>]+>"), "").trim()

@Serializable private data class ArtistsBody(val index: List<Index> = emptyList()) {
    @Serializable data class Index(val artist: List<Artist> = emptyList())
}

@Serializable private data class AlbumsBody(val album: List<Album> = emptyList())

@Serializable private data class SongsBody(val song: List<Song> = emptyList())

@Serializable private data class EntriesBody(val entry: List<Song> = emptyList())

@Serializable private data class PlaylistsBody(val playlist: List<Playlist> = emptyList())

@Serializable private data class SearchBody(
    val artist: List<Artist> = emptyList(),
    val album: List<Album> = emptyList(),
    val song: List<Song> = emptyList(),
)

@Serializable private data class QueueBody(
    val entry: List<Song> = emptyList(),
    val current: String? = null,
    val position: Double? = null,
    val changed: String? = null,
    val changedBy: String? = null,
)

@Serializable private data class LyricsBody(val structuredLyrics: List<StructuredLyrics> = emptyList())

@Serializable internal data class StructuredLyrics(
    val lang: String? = null,
    val offset: Double? = null,
    val synced: Boolean? = null,
    val line: List<Line> = emptyList(),
) {
    @Serializable data class Line(val start: Double? = null, val value: String = "")
}
