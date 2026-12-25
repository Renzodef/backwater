package app.backwater.android

import android.app.SearchManager
import android.os.Bundle
import android.provider.MediaStore
import app.backwater.app.SpokenRequest

/** What an assistant has understood. It gives the names one by one when it knows them, and always all of the words. */
fun spokenRequest(words: String?, details: Bundle?): SpokenRequest {
    fun detail(key: String) = details?.getString(key)?.trim()?.takeIf { it.isNotEmpty() }
    val artist = detail(MediaStore.EXTRA_MEDIA_ARTIST)
    val album = detail(MediaStore.EXTRA_MEDIA_ALBUM)
    @Suppress("DEPRECATION")
    val playlist = detail(MediaStore.EXTRA_MEDIA_PLAYLIST)
    val genre = detail(MediaStore.EXTRA_MEDIA_GENRE)
    val title = detail(MediaStore.EXTRA_MEDIA_TITLE)
    val all = words?.trim()?.takeIf { it.isNotEmpty() } ?: detail(SearchManager.QUERY)
    @Suppress("DEPRECATION")
    val playlistFocus = MediaStore.Audio.Playlists.ENTRY_CONTENT_TYPE
    return when (detail(MediaStore.EXTRA_MEDIA_FOCUS)) {
        MediaStore.Audio.Artists.ENTRY_CONTENT_TYPE -> SpokenRequest(SpokenRequest.Kind.Artist, artist ?: all)
        MediaStore.Audio.Albums.ENTRY_CONTENT_TYPE -> SpokenRequest(SpokenRequest.Kind.Album, album ?: all, artist)
        playlistFocus -> SpokenRequest(SpokenRequest.Kind.Playlist, playlist ?: title ?: all)
        MediaStore.Audio.Genres.ENTRY_CONTENT_TYPE -> if (genre != null) SpokenRequest(genre = genre) else SpokenRequest(name = all)
        MediaStore.Audio.Media.ENTRY_CONTENT_TYPE -> SpokenRequest(SpokenRequest.Kind.Song, title ?: all, artist)
        else -> SpokenRequest(name = all)
    }
}
