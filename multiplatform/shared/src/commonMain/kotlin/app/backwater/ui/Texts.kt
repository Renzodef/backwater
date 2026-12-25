package app.backwater.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.text.intl.Locale
import app.backwater.app.AppModel
import app.backwater.app.CoverSize
import app.backwater.app.Favorites
import app.backwater.app.LyricsSize
import app.backwater.app.Message
import app.backwater.app.ThemeChoice
import app.backwater.audio.Equalizer
import app.backwater.core.AlbumSortKey
import app.backwater.core.ArtistSortKey
import app.backwater.core.GroupTitle
import app.backwater.core.LibraryFilter
import app.backwater.core.LibraryKind
import app.backwater.core.Playlist
import app.backwater.core.PlaylistSortKey
import app.backwater.core.SongSortKey
import app.backwater.core.SortChoice
import app.backwater.core.StreamQuality
import app.backwater.core.SubsonicError
import app.backwater.player.PlayerNotice
import app.backwater.resources.*
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlin.time.Clock
import kotlin.time.Instant
import kotlinx.datetime.LocalDateTime
import kotlinx.datetime.TimeZoneContext
import kotlinx.datetime.number
import kotlinx.datetime.toLocalDateTime
import org.jetbrains.compose.resources.PluralStringResource
import org.jetbrains.compose.resources.StringResource
import org.jetbrains.compose.resources.getPluralString
import org.jetbrains.compose.resources.getString
import org.jetbrains.compose.resources.getStringArray
import org.jetbrains.compose.resources.pluralStringResource
import org.jetbrains.compose.resources.stringArrayResource
import org.jetbrains.compose.resources.stringResource

/** The same where there is no screen. */
suspend fun counted(resource: PluralStringResource, count: Int): String = getPluralString(resource, count, grouped(count))

@Composable
fun count(resource: PluralStringResource, count: Int): String = pluralStringResource(resource, count, grouped(count))

/** 1.234 or 1,234, as the language writes it. */
fun grouped(number: Int): String {
    val mark = if (Locale.current.language == "it") "." else ","
    return number.toString().reversed().chunked(3).joinToString(mark).reversed()
}

@Composable
private fun decimal(value: Double): String {
    val tenths = (abs(value) * 10).roundToLong()
    val mark = if (Locale.current.language == "it") "," else "."
    return "${tenths / 10}$mark${tenths % 10}"
}

@Composable
fun bytes(size: Long): String {
    val value = size.toDouble()
    return when {
        size < 1_000 -> "$size B"
        size < 1_000_000 -> "${(value / 1_000).roundToInt()} kB"
        size < 1_000_000_000 -> "${(value / 1_000_000).roundToInt()} MB"
        else -> "${decimal(value / 1_000_000_000)} GB"
    }
}

/** With a sign, so that it is clear in which direction. */
@Composable
fun shift(seconds: Double): String = (if (seconds >= 0.05) "+" else if (seconds <= -0.05) "−" else "") + decimal(seconds) + " s"

@Composable
fun decibels(gain: Double): String = (if (gain >= 0.05) "+" else if (gain <= -0.05) "−" else "") + decimal(gain) + " dB"

/** Hours and minutes. */
@Composable
fun length(seconds: Int): String {
    val minutes = maxOf(1, (seconds + 30) / 60)
    return if (minutes < 60) stringResource(Res.string.length_minutes, minutes)
    else if (minutes % 60 == 0) stringResource(Res.string.length_hours, minutes / 60)
    else stringResource(Res.string.length_hours, minutes / 60) + " " + stringResource(Res.string.length_minutes, minutes % 60)
}

@Composable
fun metaLine(year: Int?, songs: Int, seconds: Int): String = listOfNotNull(
    year?.takeIf { it > 0 }?.toString(),
    if (songs > 0) count(Res.plurals.songs, songs) else null,
    if (seconds > 0) length(seconds) else null,
).joinToString(" · ")

internal fun now(clock: Clock = Clock.System): LocalDateTime = clock.now().toLocalDateTime(TimeZoneContext.System.currentTimeZone())

/** Friday 25 December. */
@Composable
fun today(): String {
    val date = now()
    val day = stringArrayResource(Res.array.weekdays).getOrElse(date.dayOfWeek.ordinal) { "" }
    val month = stringArrayResource(Res.array.months).getOrElse(date.month.number - 1) { "" }
    return stringResource(Res.string.day_line, day, date.day, month)
}

@Composable
fun ago(milliseconds: Long): String {
    val minutes = (Clock.System.now() - Instant.fromEpochMilliseconds(milliseconds)).inWholeMinutes.toInt()
    return when {
        minutes < 1 -> stringResource(Res.string.just_now)
        minutes < 60 -> pluralStringResource(Res.plurals.minutes_ago, minutes, minutes)
        minutes < 24 * 60 -> pluralStringResource(Res.plurals.hours_ago, minutes / 60, minutes / 60)
        else -> pluralStringResource(Res.plurals.days_ago, minutes / (24 * 60), minutes / (24 * 60))
    }
}

@Composable
fun GroupTitle.text(): String = when (this) {
    is GroupTitle.Letter -> letter
    is GroupTitle.Year -> year.toString()
    is GroupTitle.Month -> name(stringArrayResource(Res.array.months))
    GroupTitle.UnknownDate -> stringResource(Res.string.unknown_date)
    GroupTitle.NeverPlayed -> stringResource(Res.string.never_played)
}

/** The same where there is no screen. */
suspend fun GroupTitle.name(): String = when (this) {
    is GroupTitle.Letter -> letter
    is GroupTitle.Year -> year.toString()
    is GroupTitle.Month -> name(getStringArray(Res.array.months))
    GroupTitle.UnknownDate -> getString(Res.string.unknown_date)
    GroupTitle.NeverPlayed -> getString(Res.string.never_played)
}

private fun GroupTitle.Month.name(months: List<String>): String {
    val name = months.getOrElse(month - 1) { "" }.replaceFirstChar { it.uppercase() }
    return if (year == now().year) name else "$name $year"
}

val LibraryKind.title: StringResource
    get() = when (this) {
        LibraryKind.Albums -> Res.string.albums
        LibraryKind.Artists -> Res.string.artists
        LibraryKind.Playlists -> Res.string.playlists
    }

val HistoryRow.title: StringResource
    get() = when (this) {
        HistoryRow.Recent -> Res.string.recently_played
        HistoryRow.Most -> Res.string.most_played
        HistoryRow.Rediscover -> Res.string.rediscover
    }

val AlbumSortKey.title: StringResource
    get() = when (this) {
        AlbumSortKey.Title -> Res.string.title
        AlbumSortKey.Artist -> Res.string.artist
        AlbumSortKey.Year -> Res.string.year
        AlbumSortKey.DateAdded -> Res.string.date_added
        AlbumSortKey.PlayCount -> Res.string.play_count
        AlbumSortKey.LastPlayed -> Res.string.last_played
    }

val AlbumSortKey.needsHistory: Boolean get() = this == AlbumSortKey.PlayCount || this == AlbumSortKey.LastPlayed

val ArtistSortKey.title: StringResource
    get() = when (this) {
        ArtistSortKey.Name -> Res.string.name
        ArtistSortKey.DateAdded -> Res.string.date_added
        ArtistSortKey.AlbumCount -> Res.string.number_of_albums
    }

val PlaylistSortKey.title: StringResource
    get() = when (this) {
        PlaylistSortKey.Name -> Res.string.name
        PlaylistSortKey.LastChanged -> Res.string.last_changed
        PlaylistSortKey.SongCount -> Res.string.number_of_songs
    }

val SongSortKey.title: StringResource
    get() = when (this) {
        SongSortKey.Playlist -> Res.string.playlist_order
        SongSortKey.DateAdded -> Res.string.date_added
        SongSortKey.Title -> Res.string.title
        SongSortKey.Artist -> Res.string.artist
        SongSortKey.Album -> Res.string.album
        SongSortKey.Year -> Res.string.year
    }

/** The order in words, for the line under the title. Null when there is nothing to put in order. */
val AppModel.libraryOrder: StringResource?
    get() = when (preferences.libraryKind) {
        LibraryKind.Albums -> {
            val up = preferences.albumOrder.ascending
            when (preferences.albumOrder.key) {
                AlbumSortKey.Title -> Res.string.by_title
                AlbumSortKey.Artist -> Res.string.by_artist
                AlbumSortKey.Year -> if (up) Res.string.oldest_first else Res.string.newest_first
                AlbumSortKey.DateAdded -> if (up) Res.string.first_arrivals else Res.string.latest_arrivals
                AlbumSortKey.PlayCount -> if (up) Res.string.least_played_order else Res.string.most_played_order
                AlbumSortKey.LastPlayed -> if (up) Res.string.longest_unheard else Res.string.last_played_order
            }
        }
        LibraryKind.Artists -> when (preferences.artistOrder.key) {
            ArtistSortKey.Name -> Res.string.by_name
            ArtistSortKey.DateAdded -> if (preferences.artistOrder.ascending) Res.string.first_arrivals else Res.string.latest_arrivals
            ArtistSortKey.AlbumCount -> if (preferences.artistOrder.ascending) Res.string.fewest_albums else Res.string.most_albums
        }
        LibraryKind.Playlists -> if (!canOrderPlaylists) null else when (preferences.playlistOrder.key) {
            PlaylistSortKey.Name -> Res.string.by_name
            PlaylistSortKey.LastChanged -> if (preferences.playlistOrder.ascending) Res.string.longest_unchanged else Res.string.last_changed_order
            PlaylistSortKey.SongCount -> if (preferences.playlistOrder.ascending) Res.string.fewest_songs else Res.string.most_songs
        }
    }

val SortChoice<SongSortKey>.text: StringResource
    get() = when (key) {
        SongSortKey.Playlist -> if (ascending) Res.string.playlist_order else Res.string.playlist_order_reversed
        SongSortKey.DateAdded -> if (ascending) Res.string.oldest_added_first else Res.string.latest_added_first
        SongSortKey.Title -> Res.string.sorted_by_title
        SongSortKey.Artist -> Res.string.sorted_by_artist
        SongSortKey.Album -> Res.string.sorted_by_album
        SongSortKey.Year -> Res.string.sorted_by_year
    }

@Composable
fun LibraryFilter.text(): String = when (this) {
    LibraryFilter.Downloaded -> stringResource(Res.string.filter_downloaded)
    LibraryFilter.NeverPlayed -> stringResource(Res.string.never_played)
    LibraryFilter.NotPlayedLately -> stringResource(Res.string.not_heard_lately)
}

val CoverSize.title: StringResource
    get() = when (this) {
        CoverSize.List -> Res.string.list
        CoverSize.Large -> Res.string.large_covers
        CoverSize.Medium -> Res.string.medium_covers
        CoverSize.Small -> Res.string.small_covers
        CoverSize.Wall -> Res.string.wall_of_covers
    }

val StreamQuality.title: StringResource
    get() = when (this) {
        StreamQuality.Original -> Res.string.original
        StreamQuality.High -> Res.string.quality_high
        StreamQuality.Medium -> Res.string.quality_medium
        StreamQuality.Low -> Res.string.quality_low
    }

val ThemeChoice.title: StringResource
    get() = when (this) {
        ThemeChoice.System -> Res.string.system
        ThemeChoice.Light -> Res.string.light
        ThemeChoice.Dark -> Res.string.dark
    }

val LyricsSize.title: StringResource
    get() = when (this) {
        LyricsSize.Small -> Res.string.small
        LyricsSize.Standard -> Res.string.standard
        LyricsSize.Large -> Res.string.large
        LyricsSize.ExtraLarge -> Res.string.extra_large
    }

val Equalizer.Preset.title: StringResource
    get() = when (this) {
        Equalizer.Preset.Off -> Res.string.off
        Equalizer.Preset.MoreBass -> Res.string.more_bass
        Equalizer.Preset.LessBass -> Res.string.less_bass
        Equalizer.Preset.Voice -> Res.string.clear_voices
        Equalizer.Preset.Bright -> Res.string.bright
        Equalizer.Preset.Warm -> Res.string.warm
        Equalizer.Preset.Quiet -> Res.string.quiet_listening
        Equalizer.Preset.Custom -> Res.string.custom
    }

/** Favorites have a name in every language. */
@Composable
fun Playlist.title(): String = if (id == Favorites.ID) stringResource(Res.string.favorites) else name

@Composable
fun Message.text(): String = when (kind) {
    Message.Kind.PlaysNext -> stringResource(Res.string.plays_after_this_song)
    Message.Kind.PlaysLast -> stringResource(Res.string.added_at_the_end)
    Message.Kind.NothingToPlay -> stringResource(Res.string.nothing_to_play)
    Message.Kind.PlaylistsNeedServer -> stringResource(Res.string.playlists_need_server)
    Message.Kind.AddedToPlaylist -> stringResource(Res.string.added_to, detail)
    Message.Kind.NothingFound -> stringResource(Res.string.no_results, detail)
    Message.Kind.FromServer -> detail
}

val PlayerNotice.text: StringResource
    get() = when (this) {
        PlayerNotice.NotOnDevice -> Res.string.song_not_offline
        PlayerNotice.NoConnection -> Res.string.no_connection
        PlayerNotice.Failed -> Res.string.playback_failed
        PlayerNotice.NoOutput -> Res.string.no_output
    }

/** What a car or an assistant is told. The driver never has to look at the phone. */
object Answers {
    suspend fun notSignedIn(): String = getString(Res.string.not_signed_in)
    suspend fun nothingToPlay(): String = getString(Res.string.nothing_to_play)
    suspend fun nothingFound(words: String): String = getString(Res.string.no_results, words)
    suspend fun about(notice: PlayerNotice): String = getString(notice.text)
}

suspend fun SubsonicError.text(): String = when (this) {
    is SubsonicError.InvalidServerUrl -> getString(Res.string.error_address)
    is SubsonicError.Unreachable -> getString(Res.string.error_unreachable, reason)
    is SubsonicError.Http -> getString(Res.string.error_http, status)
    is SubsonicError.NotSubsonic -> getString(Res.string.error_not_navidrome)
    is SubsonicError.WrongCredentials -> getString(Res.string.error_password)
    is SubsonicError.NotAuthorized -> getString(Res.string.error_not_allowed)
    is SubsonicError.NotFound -> getString(Res.string.error_not_found)
    is SubsonicError.Server -> message.orEmpty()
}
