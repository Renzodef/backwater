package app.backwater.app

import app.backwater.core.Album
import app.backwater.core.AlbumDetail
import app.backwater.core.AlbumSortKey
import app.backwater.core.Artist
import app.backwater.core.ArtistDetail
import app.backwater.core.ArtistInfo
import app.backwater.core.ArtistSortKey
import app.backwater.core.LibrarySort
import app.backwater.core.ListenCounts
import app.backwater.core.LyricLine
import app.backwater.core.Lyrics
import app.backwater.core.Playlist
import app.backwater.core.PlaylistDetail
import app.backwater.core.PopularSongs
import app.backwater.core.ServerInfo
import app.backwater.core.ServerProfile
import app.backwater.core.Song
import app.backwater.core.SortChoice
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant

/** An invented library for pictures, tests and a look at the app without a server. Nobody in it exists. */
object DemoLibrary {
    private class Record(val title: String, val year: Int, val tracks: List<String>)
    private class Band(val name: String, val records: List<Record>)

    private val catalogue = listOf(
        Band("Marea Bassa", listOf(
            Record("Il sale sulle mani", 2024, listOf("Porto vecchio", "Il sale sulle mani", "Lanterne", "Vento di terra", "Settembre lento", "Scogli", "Ultima barca", "Dopo la pioggia")),
            Record("Faro spento", 2021, listOf("Faro spento", "Maestrale", "Carta nautica", "Notturno", "Risalire")),
        )),
        Band("Halden Row", listOf(
            Record("Paper Rivers", 2023, listOf("Low Tide Letters", "Paper Rivers", "Glasshouse", "North Platform", "Small Hours", "Kiln", "Winter Garden")),
            Record("A Quiet Engine", 2019, listOf("Ignition", "A Quiet Engine", "Halfway Lights", "Copper", "Slow Return", "Field Notes")),
        )),
        Band("Oriel Vance", listOf(
            Record("Second Light", 2025, listOf("Second Light", "Amber Room", "Counterweight", "Linen", "Far Shore", "Evening Class", "Undertow", "Stay Awhile", "Closing Bell")),
        )),
        Band("Kōri Ensemble", listOf(
            Record("Slow Weather", 2022, listOf("Thaw", "Slow Weather", "Paper Lantern", "Ridge Line", "Still Water")),
            Record("Night Ferry", 2018, listOf("Departure", "Night Ferry", "Harbour Lights", "Open Sea", "Arrival", "Dawn Dock")),
        )),
        Band("The Lowland Choir", listOf(
            Record("Hymns for Empty Rooms", 2020, listOf("Vestibule", "Hymn I", "Stairwell", "Hymn II", "Attic Window", "Hymn III", "Leaving")),
        )),
        Band("Sabbia Nera", listOf(
            Record("Cenere e miele", 2023, listOf("Cenere", "Miele", "La strada bianca", "Ferragosto", "Vulcano", "Casa di tufo", "Ritorno")),
        )),
        Band("Mira Solen", listOf(
            Record("Tessellate", 2024, listOf("Mosaic", "Tessellate", "Blue Hour", "Parallel", "Soft Machine", "Afterimage", "Orbit", "Signal")),
            Record("Rooms", 2017, listOf("Hallway", "Kitchen Radio", "Bedroom Window", "Cellar Door")),
        )),
        Band("Brask", listOf(
            Record("Iron Meadow", 2021, listOf("Furrow", "Iron Meadow", "Black Barn", "Harrow", "Stone Wall", "Frost")),
        )),
        Band("Quartetto Levante", listOf(
            Record("Alba chiara", 2016, listOf("Preludio", "Alba chiara", "Mercato", "Siesta", "Passeggiata", "Notte")),
        )),
        Band("Juno Hale", listOf(
            Record("Field Recordings", 2022, listOf("Rain on Tin", "Field Recordings", "Bus Depot", "Wren", "Long Grass", "Powerlines", "Home")),
        )),
    )

    private val reference = Instant.fromEpochSeconds(1_797_000_000)

    val artists: List<Artist> = catalogue.mapIndexed { index, band -> Artist("artist-$index", band.name, albumCount = band.records.size, coverArt = "demo:artist-$index") }

    val albums: List<Album> = catalogue.flatMapIndexed { band, entry -> entry.records.mapIndexed { record, album -> Triple(band, record, album) } }
        .mapIndexed { number, (band, record, album) ->
            Album(
                "album-$band-$record", album.title, artist = catalogue[band].name, artistId = "artist-$band", coverArt = "demo:album-$band-$record",
                songCount = album.tracks.size, duration = album.tracks.indices.sumOf { duration(band * 3 + record, it) }, playCount = number * 37 % 23,
                created = reference - (number * 7 % 15 * 3).days, played = reference - (number * 5 % 11).days, year = album.year,
            )
        }.let { LibrarySort.albums(it, SortChoice(AlbumSortKey.DateAdded, false)) }

    private fun duration(album: Int, track: Int): Int = 168 + (album * 53 + track * 97) % 190

    fun songs(album: Album): List<Song> {
        val (band, record) = album.id.split('-').mapNotNull { it.toIntOrNull() }.takeIf { it.size == 2 } ?: return emptyList()
        return catalogue[band].records[record].tracks.mapIndexed { index, title ->
            Song(
                "${album.id}-$index", title, album = album.name, albumId = album.id, artist = album.artist, artistId = album.artistId, track = index + 1, discNumber = 1,
                year = album.year, coverArt = album.coverArt, duration = duration(band * 3 + record, index), bitRate = 1411, suffix = "flac",
                musicBrainzId = "00000000-0000-4000-8000-" + (band * 1000 + record * 100 + index).toString().padStart(12, '0'),
            )
        }
    }

    /** Invented records that make the library as large as a real one. */
    val archive: List<Album> = run {
        val first = listOf("Quiet", "Northern", "Paper", "Amber", "Hollow", "Second", "Silver", "Lento", "Bianco", "Distant", "Velvet", "Sotto", "Early", "Winter")
        val second = listOf("Harbour", "Rooms", "Machines", "Giardino", "Signals", "Letters", "Orchard", "Mare", "Engines", "Lanterns", "Weather", "Tides", "Corridors")
        val genres = listOf("Ambient", "Folk", "Jazz", "Doom Metal", "Post-Rock")
        List(168) { index ->
            val artist = artists[index * 7 % artists.size]
            Album(
                "archive-$index", "${first[index % first.size]} ${second[index * 5 % second.size]}", artist = artist.name, artistId = artist.id,
                coverArt = "demo:archive-$index", songCount = 9, playCount = if (index % 4 == 0) 0 else index % 17, created = reference - (46 + index * 5).days,
                played = if (index % 4 == 0) null else reference - (20 + index * 13 % 400).days, year = 1988 + index * 11 % 37, genre = genres[index % genres.size],
            )
        }
    }

    val playlists = listOf(
        Playlist("playlist-0", "Strada di notte", songCount = 18, duration = 4380, coverArt = "demo:playlist-0"),
        Playlist("playlist-1", "Slow mornings", songCount = 24, duration = 5640, coverArt = "demo:playlist-1"),
        Playlist("playlist-2", "Per lavorare", songCount = 41, duration = 9900, coverArt = "demo:playlist-2"),
    )

    val lyrics = Lyrics(
        listOf(
            "The harbour keeps its breath tonight",
            "Ropes asleep along the pier",
            "",
            "I count the lamps from left to right",
            "And every one of them is near",
            "",
            "Salt on my hands, salt on the stairs",
            "A door left open to the tide",
            "Whatever comes, it finds us there",
            "With nothing left we need to hide",
            "",
            "So let the water take the sound",
            "And bring it back a little slow",
            "The things we lost are still around",
            "They only moved where rivers go",
        ).mapIndexed { index, text -> LyricLine(index, 18 + index * 4.4, text) },
        isSynced = true, language = "eng",
    )

    fun fill(model: AppModel, playing: Boolean = true) {
        fill(model.library)
        model.showDemo(ServerProfile(remoteUrl = "https://music.example.org", username = "listener"), ServerInfo("1.16.1", "navidrome", "0.65.0", true))
        if (playing) model.player.play(songs(albums[0]), startAt = 1, position = 47.0)
    }

    /** Only the lists, also over those of a real server. */
    fun fill(library: Library) {
        library.artists = LibrarySort.artists(artists, SortChoice(ArtistSortKey.Name, true))
        library.albums = albums + archive
        library.recentlyPlayed = LibrarySort.albums(albums, SortChoice(AlbumSortKey.LastPlayed, false)).take(8)
        library.mostPlayed = LibrarySort.albums(albums, SortChoice(AlbumSortKey.PlayCount, false)).take(8)
        library.playlists = playlists
        for (album in albums) {
            library.seed("album.${album.id}", AlbumDetail(album, songs(album)))
            for (song in songs(album)) library.seed("lyrics.${song.id}", lyrics)
            // The song that names the album is the one people know.
            library.seed("listens.${album.id}", ListenCounts.now(songs(album).associate { PopularSongs.recording(it)!! to if (it.title == album.name) 9000 else 2000 }))
        }
        // The archive has no songs of its own, so it borrows them.
        for ((index, album) in archive.withIndex()) {
            val songs = songs(albums[index % albums.size]).map { it.copy(id = "${album.id}-${it.track}", album = album.name, albumId = album.id, artist = album.artist, coverArt = album.coverArt) }
            library.seed("album.${album.id}", AlbumDetail(album, songs))
        }
        val biography = "A small band from a harbour town, writing slow songs about tides, rooms and the long way home. " +
            "Three records in, they still rehearse in the same boathouse where they started."
        for (artist in artists) {
            library.seed("artist.${artist.id}", ArtistDetail(artist, (albums + archive).filter { it.artistId == artist.id }))
            library.seed("artistInfo.${artist.id}", ArtistInfo(biography, artists.filter { it.id != artist.id }.take(4)))
        }
        for ((index, playlist) in playlists.withIndex()) {
            val songs = albums.filterIndexed { place, _ -> (place + index) % 3 == 0 }.flatMap { songs(it).take(3) }
            library.seed("playlist.${playlist.id}", PlaylistDetail(playlist.copy(songCount = songs.size, duration = songs.sumOf { it.duration ?: 0 }), songs))
        }
        library.showStarred((songs(albums[0]).take(3) + songs(albums[3]).take(2)).mapIndexed { index, song -> song.copy(starred = reference - index.days) })
        library.hasLoaded = true
    }
}
