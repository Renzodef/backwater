@file:OptIn(ExperimentalSerializationApi::class)

package app.backwater.core

import kotlin.time.Instant
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNames

/** The same reader for what a server sends and for what is kept on the device. */
val BackwaterJson = Json {
    ignoreUnknownKeys = true
    isLenient = true
    coerceInputValues = true
    explicitNulls = false
}

@Serializable
data class Artist(
    val id: String,
    val name: String = "",
    val sortName: String? = null,
    val albumCount: Int? = null,
    val coverArt: String? = null,
)

@Serializable
data class Album(
    val id: String,
    @JsonNames("title", "album") val name: String = "",
    val artist: String? = null,
    val artistId: String? = null,
    val coverArt: String? = null,
    val songCount: Int? = null,
    val duration: Int? = null,
    val playCount: Int? = null,
    @Serializable(InstantSerializer::class) val created: Instant? = null,
    @Serializable(InstantSerializer::class) val played: Instant? = null,
    val year: Int? = null,
    val genre: String? = null,
    val sortName: String? = null,
    /** Everyone the album is credited to. A split has more artists than [artistId] can tell. */
    val artists: List<ArtistReference> = emptyList(),
) {
    @Serializable
    data class ArtistReference(val id: String = "")

    fun isBy(artistId: String): Boolean = this.artistId == artistId || artists.any { it.id == artistId }
}

@Serializable
data class ReplayGain(
    val trackGain: Double? = null,
    val albumGain: Double? = null,
    val trackPeak: Double? = null,
    val albumPeak: Double? = null,
    val baseGain: Double? = null,
    val fallbackGain: Double? = null,
) {
    internal val track: Double? get() = measured(trackGain, trackPeak)
    internal val album: Double? get() = measured(albumGain, albumPeak)

    /** Some servers send zeros instead of leaving the values out. */
    private fun measured(gain: Double?, peak: Double?): Double? =
        gain?.takeIf { it.isFinite() && !(it == 0.0 && (peak ?: 1.0) == 1.0) }
}

@Serializable
data class Song(
    val id: String,
    val title: String = "",
    val album: String? = null,
    val albumId: String? = null,
    val artist: String? = null,
    val artistId: String? = null,
    val track: Int? = null,
    val discNumber: Int? = null,
    val year: Int? = null,
    val genre: String? = null,
    val coverArt: String? = null,
    val duration: Int? = null,
    val bitRate: Int? = null,
    val suffix: String? = null,
    val contentType: String? = null,
    val size: Long? = null,
    val playCount: Int? = null,
    @Serializable(InstantSerializer::class) val created: Instant? = null,
    @Serializable(InstantSerializer::class) val played: Instant? = null,
    val replayGain: ReplayGain? = null,
    /** When the song got its heart. */
    @Serializable(InstantSerializer::class) val starred: Instant? = null,
    /** The recording in the tags of the file. */
    val musicBrainzId: String? = null,
)

@Serializable
data class Playlist(
    val id: String,
    val name: String = "",
    val comment: String? = null,
    val owner: String? = null,
    @SerialName("public") val isPublic: Boolean? = null,
    val songCount: Int? = null,
    val duration: Int? = null,
    val coverArt: String? = null,
    @Serializable(InstantSerializer::class) val changed: Instant? = null,
)

@Serializable
data class AlbumDetail(val album: Album, val songs: List<Song>) {
    val discs: List<List<Song>> get() = songs.groupBy { it.discNumber ?: 1 }.toList().sortedBy { it.first }.map { it.second }
}

@Serializable
data class ArtistDetail(val artist: Artist, val albums: List<Album>)

@Serializable
data class ArtistInfo(
    val biography: String? = null,
    @SerialName("similarArtist") val similarArtists: List<Artist> = emptyList(),
)

@Serializable
data class PlaylistDetail(val playlist: Playlist, val songs: List<Song>)

data class SearchResults(
    val artists: List<Artist> = emptyList(),
    val albums: List<Album> = emptyList(),
    val songs: List<Song> = emptyList(),
)

@Serializable
data class ServerInfo(
    val version: String,
    val type: String? = null,
    val serverVersion: String? = null,
    val openSubsonic: Boolean = false,
)

/** The queue that the server keeps for a user, whichever app saved it last. */
data class SavedQueue(
    val songs: List<Song>,
    val currentId: String?,
    val position: Double,
    val changed: Instant?,
    val changedBy: String?,
)

enum class AlbumListKind(val key: String) {
    Newest("newest"),
    Recent("recent"),
    Frequent("frequent"),
    AlphabeticalByName("alphabeticalByName"),
}

enum class StreamQuality(val maxBitRate: Int?) {
    Original(null),
    High(320),
    Medium(192),
    Low(128),
}

object Formatting {
    fun duration(seconds: Int): String {
        val hours = seconds / 3600
        val minutes = seconds % 3600 / 60
        val rest = (seconds % 60).toString().padStart(2, '0')
        return if (hours > 0) "$hours:${minutes.toString().padStart(2, '0')}:$rest" else "$minutes:$rest"
    }

    fun duration(seconds: Double): String = duration(if (seconds.isFinite()) seconds.coerceAtLeast(0.0).toInt() else 0)
}
