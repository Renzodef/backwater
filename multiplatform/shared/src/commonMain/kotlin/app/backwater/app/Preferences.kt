package app.backwater.app

import app.backwater.audio.Equalizer
import app.backwater.core.AlbumSortKey
import app.backwater.core.ArtistSortKey
import app.backwater.core.LibraryKind
import app.backwater.core.PlaylistSortKey
import app.backwater.core.ServerProfile
import app.backwater.core.SongSortKey
import app.backwater.core.SortChoice
import app.backwater.core.StreamQuality
import app.backwater.core.SubsonicCredentials
import kotlin.math.roundToInt
import kotlinx.serialization.Serializable

enum class ThemeChoice { System, Light, Dark }

enum class CoverSize { List, Large, Medium, Small, Wall }

enum class LyricsSize { Small, Standard, Large, ExtraLarge }

enum class CoverLimit(val bytes: Long?) {
    Small(100_000_000), Medium(250_000_000), Standard(500_000_000), Large(1_000_000_000), None(null),
}

/** What the user chose. It stays on this device. */
@Serializable
data class Preferences(
    val wifiQuality: StreamQuality = StreamQuality.Original,
    val mobileQuality: StreamQuality = StreamQuality.High,
    val downloadQuality: StreamQuality = StreamQuality.Original,
    val downloadsOnMobile: Boolean = false,
    val downloadsFavorites: Boolean = false,
    val isOffline: Boolean = false,
    val reportsPlays: Boolean = true,
    val hasEvenVolume: Boolean = false,
    /** Stars on the songs of an album that people play most. Off, because another service is asked for them. */
    val showsPopularSongs: Boolean = false,
    val equalizer: Equalizer = Equalizer(),
    val theme: ThemeChoice = ThemeChoice.System,
    val lyricsSize: LyricsSize = LyricsSize.Standard,
    val coverSize: CoverSize = CoverSize.Medium,
    val coverLimit: CoverLimit = CoverLimit.Standard,
    val libraryKind: LibraryKind = LibraryKind.Albums,
    val albumOrder: SortChoice<AlbumSortKey> = SortChoice(AlbumSortKey.DateAdded, false),
    val artistOrder: SortChoice<ArtistSortKey> = SortChoice(ArtistSortKey.Name, true),
    val playlistOrder: SortChoice<PlaylistSortKey> = SortChoice(PlaylistSortKey.Name, true),
    /** Only for playlists that are not in their own order. */
    val playlistOrders: Map<String, SortChoice<SongSortKey>> = emptyMap(),
    /** Seconds by which the words of a song come earlier. Only for songs that were corrected. */
    val lyricsOffsets: Map<String, Double> = emptyMap(),
    /** Milliseconds since 1970. */
    val lastSync: Long? = null,
    /** The last offer to go on with the music of another device that was answered. */
    val answeredOffer: Long? = null,
    /** False once the server has failed to convert a song, for example because it has no FFmpeg. */
    val serverConverts: Boolean = true,
    val conversionChecked: Long? = null,
    /** Tells this device from others with the same name. */
    val deviceTag: String = "",
) {
    fun songOrder(id: String): SortChoice<SongSortKey> = playlistOrders[id] ?: ownOrder(id)

    fun withSongOrder(id: String, order: SortChoice<SongSortKey>) =
        copy(playlistOrders = if (order == ownOrder(id)) playlistOrders - id else playlistOrders + (id to order))

    fun lyricsOffset(songId: String): Double = lyricsOffsets[songId] ?: 0.0

    fun withLyricsOffset(songId: String, seconds: Double): Preferences {
        // Whole tenths, so that ten small steps are one second and going back gives nothing.
        val tenths = (seconds.coerceIn(-10.0, 10.0) * 10).roundToInt()
        return copy(lyricsOffsets = if (tenths == 0) lyricsOffsets - songId else lyricsOffsets + (songId to tenths / 10.0))
    }

    /** What belongs to a server is forgotten with it. */
    fun signedOut() = copy(playlistOrders = emptyMap(), lyricsOffsets = emptyMap(), lastSync = null, answeredOffer = null, isOffline = false, serverConverts = true, conversionChecked = null)

    companion object {
        fun ownOrder(id: String): SortChoice<SongSortKey> =
            if (id == Favorites.ID) SortChoice(SongSortKey.DateAdded, false) else SortChoice(SongSortKey.Playlist, true)
    }
}

/** The songs with a heart, as a playlist that is always there. */
object Favorites {
    const val ID = "backwater.favorites"
}

/** Everything that is needed to reach the server again. The password is not part of it. */
@Serializable
internal data class SavedAccount(val profile: ServerProfile, val credentials: SubsonicCredentials)
