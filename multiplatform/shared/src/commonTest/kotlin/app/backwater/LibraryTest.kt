package app.backwater

import app.backwater.core.Album
import app.backwater.core.AlbumSortKey
import app.backwater.core.Artist
import app.backwater.core.ArtistSortKey
import app.backwater.core.BackwaterJson
import app.backwater.core.DownloadIndex
import app.backwater.core.DownloadedSong
import app.backwater.core.EvenVolume
import app.backwater.core.FavoriteDownloads
import app.backwater.core.Formatting
import app.backwater.core.GroupTitle
import app.backwater.core.LibraryFacts
import app.backwater.core.LibraryFilter
import app.backwater.core.LibraryGroups
import app.backwater.core.LibrarySort
import app.backwater.core.PendingAction
import app.backwater.core.PendingActions
import app.backwater.core.Playlist
import app.backwater.core.PlaylistSortKey
import app.backwater.core.arrivals
import app.backwater.core.ReplayGain
import app.backwater.core.SearchHit
import app.backwater.core.SearchIndex
import app.backwater.core.SearchQuery
import app.backwater.core.SearchResults
import app.backwater.core.Song
import app.backwater.core.SongSortKey
import app.backwater.core.SortChoice
import app.backwater.core.SubsonicDates
import app.backwater.core.filteredAlbums
import app.backwater.core.filteredArtists
import app.backwater.core.filteredPlaylists
import app.backwater.core.rediscovered
import app.backwater.core.suggestedFilters
import kotlin.math.pow
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Instant
import kotlinx.datetime.TimeZone

private fun at(seconds: Long) = Instant.fromEpochSeconds(seconds)
private fun day(text: String) = Instant.parse(text + "T12:00:00Z")

class LibrarySortTest {
    private val albums = listOf(
        Album("1", "The Weir", artist = "Pale Fjord", playCount = 4, created = at(300), year = 1979),
        Album("2", "Æther", artist = "Tide", created = at(100), year = 1996),
        Album("3", "Il molo nuovo", artist = "Il Teatro delle Maree", playCount = 9, year = 0),
        Album("4", "Album 10", artist = "Zed", created = at(200), year = 2001),
        Album("5", "Album 2", artist = "Zed", year = 2001),
    )

    private fun ids(key: AlbumSortKey, ascending: Boolean) = LibrarySort.albums(albums, SortChoice(key, ascending)).joinToString("") { it.id }

    @Test fun titlesIgnoreArticlesAndAccentsAndReadNumbers() {
        assertEquals(listOf("Æther", "Album 2", "Album 10", "Il molo nuovo", "The Weir"), LibrarySort.albums(albums, SortChoice(AlbumSortKey.Title, true)).map { it.name })
    }

    @Test fun missingValuesGoLastInBothDirections() {
        assertEquals("14253", ids(AlbumSortKey.DateAdded, false))
        assertEquals("24153", ids(AlbumSortKey.DateAdded, true))
        assertEquals("12543", ids(AlbumSortKey.Year, true))
        assertEquals("31", ids(AlbumSortKey.PlayCount, false).take(2))
    }

    @Test fun songsOfAPlaylistKeepTheirAlbumsTogether() {
        val songs = listOf(
            Song("1", "Zinc", album = "The Weir", albumId = "w", artist = "Pale Fjord", track = 10, year = 1979),
            Song("2", "The Barge", album = "Æther", albumId = "a", artist = "Tide", track = 2),
            Song("3", "Mist", album = "The Weir", albumId = "w", artist = "Pale Fjord", track = 9, year = 1979),
            Song("4", "Anchor", album = "The Weir", albumId = "w", artist = "Pale Fjord", track = 1, discNumber = 2, year = 1979),
            Song("5", "Écluse", album = "Harbour", albumId = "h", artist = "Pale Fjord", track = 5, year = 1984),
            Song("6", "Untitled", album = "Æther", albumId = "a", track = 1),
        )
        val expected = mapOf(
            (SongSortKey.Playlist to true) to "123456", (SongSortKey.Playlist to false) to "654321",
            (SongSortKey.DateAdded to false) to "123456", (SongSortKey.DateAdded to true) to "654321",
            (SongSortKey.Title to true) to "425361", (SongSortKey.Artist to true) to "531426", (SongSortKey.Artist to false) to "253146",
            (SongSortKey.Album to true) to "625314", (SongSortKey.Year to true) to "314562", (SongSortKey.Year to false) to "531462",
        )
        for ((order, ids) in expected) assertEquals(ids, LibrarySort.songs(songs, SortChoice(order.first, order.second)).joinToString("") { it.id }, "$order")
    }

    @Test fun artistsAndTheirSections() {
        val artists = listOf(Artist("a", "Élan"), Artist("b", "The Cove"), Artist("c", "4 Venti"), Artist("d", "Bölge"))
        assertEquals(listOf("4 Venti", "Bölge", "The Cove", "Élan"), LibrarySort.artists(artists, SortChoice(ArtistSortKey.Name, true)).map { it.name })
        assertEquals(listOf("E", "C", "#", "B"), artists.map { LibrarySort.sectionTitle(it.name) })
    }

    @Test fun readsDatesAndDurations() {
        assertEquals(SubsonicDates.parse("2024-03-10T02:19:35Z"), SubsonicDates.parse("2024-03-10T04:19:35+02:00"))
        assertNotNull(SubsonicDates.parse("2024-03-10T02:19:35.784818075Z"))
        assertNotNull(SubsonicDates.parse("2024-03-10T02:19:35"))
        assertEquals(at(1_710_037_175), SubsonicDates.parse("1710037175000"))
        assertNull(SubsonicDates.parse("soon"))
        assertEquals(listOf("0:00", "1:05", "1:02:05"), listOf(0, 65, 3725).map(Formatting::duration))
        assertEquals("0:00", Formatting.duration(Double.NaN))
    }
}

class DownloadIndexTest {
    private fun entry(song: Song, bytes: Long = 1, at: Long = 10) = DownloadedSong(song, song.id, bytes, at(at))

    @Test fun rebuildsTheLibraryWithoutAConnection() {
        var index = DownloadIndex()
            .adding(entry(Song("s2", "Two", album = "Kelp", albumId = "al1", artist = "Ardesia", artistId = "a1", track = 2, duration = 100), 200, 10))
            .adding(entry(Song("s1", "One", album = "Kelp", albumId = "al1", artist = "Ardesia", artistId = "a1", track = 1, duration = 50), 100, 20))
            .adding(entry(Song("s3", "Solo", album = "Other", albumId = "al2", artist = "Bölge", artistId = "a2"), 50, 10))
        assertEquals(350, index.totalBytes)
        assertEquals(listOf("s1", "s2"), index.albumSongs("al1").map { it.id })
        assertEquals(listOf("al1", "al2"), index.albums.map { it.id })
        assertEquals(150, index.albums[0].duration)
        assertEquals(listOf("Ardesia", "Bölge"), index.artists.map { it.name })
        index = index.pinning(Album("al1", "Kelp (Deluxe)", artistId = "a1"))
        assertEquals("Kelp (Deluxe)", index.albums[0].name)
        assertEquals(2, index.albums[0].songCount)
        assertEquals(index, BackwaterJson.decodeFromString(BackwaterJson.encodeToString(index)))
        assertEquals(listOf("al1"), index.removing("s3").albums.map { it.id })
    }

    @Test fun playlistsKeepTheirSongOrder() {
        var index = DownloadIndex().pinning(Playlist("p1", "Low tide"), listOf("s2", "s1"))
        assertFalse(index.isPlaylistComplete("p1"))
        index = index.adding(entry(Song("s1"))).adding(entry(Song("s2")))
        assertEquals(listOf("s2", "s1"), index.playlistDetail("p1")?.songs?.map { it.id })
        assertTrue(index.isPlaylistComplete("p1"))
        assertNull(index.unpinningPlaylist("p1").playlistDetail("p1"))
    }

    @Test fun favoritesAreDownloadedOnceAndLeaveWithTheHeart() {
        val one = Song("s1", albumId = "a1")
        val two = Song("s2", albumId = "a2")
        val first = FavoriteDownloads().plan(listOf(one, two), DownloadIndex().adding(entry(one)), removing = true)
        assertEquals(listOf(two), first.songs)
        val index = DownloadIndex().adding(entry(one)).adding(entry(two))
        val own = first.next.owning(first.songs)
        assertTrue(own.plan(listOf(one, two), DownloadIndex(), removing = true).songs.isEmpty())
        assertTrue(own.plan(emptyList(), index, removing = false).removedSongs.isEmpty())
        assertEquals(listOf("s2"), own.plan(emptyList(), index, removing = true).removedSongs)
        assertTrue(own.releasing(listOf(two)).plan(emptyList(), index, removing = true).removedSongs.isEmpty())
        assertTrue(own.plan(emptyList(), index.pinning(Playlist("p"), listOf("s2")), removing = true).removedSongs.isEmpty())
        assertEquals(listOf(two), own.forgettingMissing(DownloadIndex()).plan(listOf(two), DownloadIndex(), removing = true).songs)
        assertTrue(FavoriteDownloads().removedAll(listOf(two)).plan(listOf(two), DownloadIndex(), removing = true).songs.isEmpty())
    }

    @Test fun onlyTheLastWordOnAHeartIsSent() {
        val pending = PendingActions().adding(PendingAction("s1", starred = true)).adding(PendingAction("s1", playedAt = 5))
            .adding(PendingAction("s2", starred = true)).adding(PendingAction("s1", starred = false))
        assertEquals(listOf(PendingAction("s1", playedAt = 5), PendingAction("s2", starred = true), PendingAction("s1", starred = false)), pending.items)
    }
}

class LibraryBrowsingTest {
    private val albums = listOf(
        Album("old", "Old", artist = "Alpha", artistId = "a", playCount = 9, created = day("2025-03-01"), played = day("2025-05-01"), year = 1994, genre = "Doom Metal"),
        Album("new", "New", artist = "Alpha", artistId = "a", playCount = 2, created = day("2026-12-02"), played = day("2026-12-20"), year = 1999, genre = "Doom Metal"),
        Album("silent", "Silent", artist = "Beta", artistId = "b", created = day("2026-12-09"), year = 2021, genre = "Jazz"),
        Album("plain", "Plain", artist = "Gamma", artistId = "c", playCount = 4, played = day("2026-11-01")),
    )
    private val facts = LibraryFacts(downloadedAlbums = setOf("new"), downloadedSongs = setOf("1"), quietSince = day("2026-06-26"))

    private fun ids(vararg filters: LibraryFilter) = albums.filteredAlbums(filters.toSet(), facts).map { it.id }

    @Test fun showsWhatEachFilterSays() {
        assertEquals(4, ids().size)
        assertEquals(listOf("new"), ids(LibraryFilter.Downloaded))
        assertEquals(listOf("silent"), ids(LibraryFilter.NeverPlayed))
        assertEquals(listOf("old"), ids(LibraryFilter.NotPlayedLately))
        // Together they narrow each other down.
        assertTrue(ids(LibraryFilter.Downloaded, LibraryFilter.NeverPlayed).isEmpty())
        val facts = facts.copy(downloadedAlbums = setOf("new", "silent"))
        assertEquals(listOf("silent"), albums.filteredAlbums(setOf(LibraryFilter.Downloaded, LibraryFilter.NeverPlayed), facts).map { it.id })
    }

    @Test fun readsAnArtistFromTheirAlbums() {
        val artists = listOf(Artist("a", "Alpha"), Artist("b", "Beta"), Artist("c", "Gamma"), Artist("d", "Delta"))
        fun names(filter: LibraryFilter) = artists.filteredArtists(setOf(filter), facts, albums).map { it.name }
        assertEquals(listOf("Beta"), names(LibraryFilter.NeverPlayed))
        assertTrue(names(LibraryFilter.NotPlayedLately).isEmpty())
    }

    @Test fun playlistsOnlyKnowDownloads() {
        val playlists = listOf(Playlist("p1"), Playlist("p2"))
        val facts = facts.copy(downloadedPlaylists = setOf("p2"))
        assertEquals(2, playlists.filteredPlaylists(setOf(LibraryFilter.NeverPlayed), facts).size)
        assertEquals(listOf("p2"), playlists.filteredPlaylists(setOf(LibraryFilter.Downloaded), facts).map { it.id })
    }

    @Test fun suggestsOnlyFiltersWithSomethingToShow() {
        assertEquals(LibraryFilter.entries.toList(), suggestedFilters(albums, facts))
        assertTrue(suggestedFilters(listOf(albums[3]), LibraryFacts(quietSince = facts.quietSince)).isEmpty())
    }

    @Test fun rediscoversTheSameAlbumsAllDay() {
        val quiet = List(60) { Album("q$it", "$it", playCount = it, played = day("2025-01-01")) } + albums
        val first = quiet.rediscovered(facts, 10)
        assertEquals(10, first.size)
        assertEquals(first, quiet.rediscovered(facts, 10))
        assertTrue(first.all { (it.playCount ?: 0) >= 30 })
    }

    @Test fun groupsFollowTheOrder() {
        fun titles(key: AlbumSortKey, ascending: Boolean) =
            LibraryGroups.albums(LibrarySort.albums(albums, SortChoice(key, ascending)), key, TimeZone.UTC).map { it.title }
        assertEquals(listOf(GroupTitle.Month(2026, 12), GroupTitle.Month(2025, 3), GroupTitle.UnknownDate), titles(AlbumSortKey.DateAdded, false))
        assertEquals("NOPS".map { GroupTitle.Letter("$it") }, titles(AlbumSortKey.Title, true))
        assertEquals(listOf(GroupTitle.Year(2021), GroupTitle.Year(1999), GroupTitle.Year(1994), GroupTitle.UnknownDate), titles(AlbumSortKey.Year, false))
        assertEquals(listOf<GroupTitle?>(null), titles(AlbumSortKey.PlayCount, false))
        assertEquals(listOf("2021", "1999", "1994", null), titles(AlbumSortKey.Year, false).map { it?.mark })
        assertEquals(listOf(null, null, null), titles(AlbumSortKey.DateAdded, false).map { it?.mark })
    }

    @Test fun artistsFollowTheirNewestAlbum() {
        val split = Album("split", "Split", artistId = "b", created = day("2026-12-20"), artists = listOf(Album.ArtistReference("b"), Album.ArtistReference("d")))
        val arrivals = (albums + split).arrivals
        assertEquals(mapOf("a" to day("2026-12-02"), "b" to day("2026-12-20"), "d" to day("2026-12-20")), arrivals)
        val artists = "abcd".map { Artist("$it", "Name $it") }
        val newest = LibrarySort.artists(artists, SortChoice(ArtistSortKey.DateAdded, false), arrivals)
        assertEquals("bdac", newest.joinToString("") { it.id })
        // Without a date they stay at the end in both directions.
        assertEquals("abdc", LibrarySort.artists(artists, SortChoice(ArtistSortKey.DateAdded, true), arrivals).joinToString("") { it.id })
        assertEquals(listOf(GroupTitle.Month(2026, 12), GroupTitle.UnknownDate), LibraryGroups.artists(newest, ArtistSortKey.DateAdded, arrivals, TimeZone.UTC).map { it.title })
    }

    @Test fun playlistsByNameChangeAndLength() {
        val playlists = listOf(
            Playlist("1", "The road", songCount = 4, changed = day("2026-01-01")), Playlist("2", "Alba", songCount = 30, changed = day("2025-01-01")),
            Playlist("3", "Night 10"), Playlist("4", "Night 9", songCount = 4, changed = day("2026-06-01")),
        )
        fun ids(key: PlaylistSortKey, ascending: Boolean) = LibrarySort.playlists(playlists, SortChoice(key, ascending)).joinToString("") { it.id }
        assertEquals("2431", ids(PlaylistSortKey.Name, true))
        assertEquals("4123", ids(PlaylistSortKey.LastChanged, false))
        assertEquals("2413", ids(PlaylistSortKey.SongCount, false))
    }
}

class SearchIndexTest {
    private val index = SearchIndex(
        artists = listOf(Artist("1", "Kōri Ensemble"), Artist("2", "Night Choir"), Artist("3", "Ka/Ru")),
        albums = listOf(Album("1", "Night Ferry", artist = "Kōri Ensemble"), Album("2", "Goodnight", artist = "Brask"), Album("3", "Back to Shore", artist = "Ka/Ru")),
        playlists = listOf(Playlist("1", "Strada di notte")),
        songs = listOf(Song("1", "Notturno", artist = "Marea"), Song("2", "Notte", artist = "Levante", playCount = 5)),
    )

    private fun names(text: String, extra: SearchResults = SearchResults()) = index.hits(text, extra).map { it.name }

    @Test fun putsTheClosestNameFirst() {
        assertEquals(listOf("Night Choir", "Night Ferry", "Goodnight"), names("night"))
        assertEquals(listOf("Notte", "Notturno", "Strada di notte"), names("nott"))
    }

    @Test fun ignoresAccentsCaseAndSigns() {
        assertEquals("Kōri Ensemble", names("KORI").first())
        assertEquals(listOf("Ka/Ru", "Back to Shore"), names("ka/ru"))
        assertEquals(listOf("Back to Shore"), names("ka ru back"))
        assertEquals(listOf("Night Ferry"), names("kori ferry"))
        assertTrue(names("   ").isEmpty())
        assertTrue(names("nothing like this").isEmpty())
    }

    @Test fun addsTheServersAnswersWithoutRepeating() {
        val extra = SearchResults(songs = listOf(Song("2", "Notte"), Song("9", "Buonanotte"), Song("8", "Aliases")))
        assertEquals(listOf("Notte", "Strada di notte", "Buonanotte", "Aliases"), names("notte", extra))
        assertEquals(listOf("Notte", "Strada di notte", "Buonanotte"), index.hits("notte", extra, trustsExtra = false).map { it.name })
    }

    @Test fun findsANameThatWasHeardALittleWrong() {
        assertEquals("Kōri Ensemble", index.closest("cori ansemble")?.name)
        assertEquals("Goodnight", index.closest("good nigt")?.name)
        assertEquals("Goodnight", index.closest("Goodnigh") { it is SearchHit.OfAlbum }?.name)
        assertNull(index.closest("Goodnigh") { it is SearchHit.OfArtist })
        assertNull(index.closest("Nothing like this"))
        // Short words are close to everything.
        assertNull(index.closest("Kar"))
    }

    @Test fun knowsWhoseMusicItIs() {
        assertTrue(SearchHit.OfArtist(Artist("1", "Kōri Ensemble")).isBy("kori"))
        assertTrue(SearchHit.OfAlbum(Album("1", "Night Ferry", artist = "Kōri Ensemble")).isBy("Kori Ensemble"))
        assertFalse(SearchHit.OfPlaylist(Playlist("1", "Kōri")).isBy("Kori"))
    }

    @Test fun highlightsTheStartOfAWord() {
        assertEquals(8..12, SearchIndex.highlight("NOTTE", "Annotte notte"))
        assertEquals(0..3, SearchIndex.highlight("kori", "Kōri"))
        assertNull(SearchIndex.highlight("x", "Kōri"))
    }
}

class SearchQueryTest {
    @Test fun keepsPlainQueriesAsTheyAre() {
        assertEquals(listOf("marea bassa"), SearchQuery.candidates("  marea   bassa "))
        assertEquals(emptyList(), SearchQuery.candidates(" \n"))
    }

    @Test fun dropsSpokenCommandsAndConnectors() {
        assertEquals(listOf("Metti Faro spento dei Marea Bassa", "Faro spento Marea Bassa"), SearchQuery.candidates("Metti Faro spento dei Marea Bassa"))
        assertEquals(listOf("play Paper Rivers by Halden Row", "Paper Rivers Halden Row"), SearchQuery.candidates("play Paper Rivers by Halden Row"))
        assertEquals(listOf("cerca l’album Tessellate", "Tessellate"), SearchQuery.candidates("cerca l’album Tessellate"))
        assertEquals(listOf("le canzoni di Brask", "Brask"), SearchQuery.candidates("le canzoni di Brask"))
    }

    @Test fun neverReturnsAnEmptyQuery() {
        assertEquals(listOf("the"), SearchQuery.candidates("the"))
        assertEquals(listOf("..."), SearchQuery.candidates("..."))
    }
}

class EvenVolumeTest {
    private fun volume(gain: ReplayGain?, inAlbum: Boolean = false) = EvenVolume.volume(Song("1", replayGain = gain), inAlbum)

    @Test fun turnsLoudSongsDownAndNeverRaisesQuietOnes() {
        val gain = ReplayGain(trackGain = -6.0, albumGain = -12.0)
        assertEquals(0.501f, volume(gain), 0.01f)
        assertEquals(0.251f, volume(gain, inAlbum = true), 0.01f)
        assertEquals(1f, volume(ReplayGain(trackGain = 20.0)))
        assertEquals(0.501f, volume(ReplayGain(trackGain = -6.0), inAlbum = true), 0.01f)
        assertEquals(0.501f, volume(ReplayGain(albumGain = -6.0)), 0.01f)
    }

    @Test fun songsWithoutTagsCountAsTypical() {
        val expected = 10.0.pow(EvenVolume.TYPICAL_GAIN / 20).toFloat()
        assertEquals(expected, volume(null))
        assertEquals(expected, volume(ReplayGain(0.0, 0.0, 1.0, 1.0)))
        assertEquals(0.501f, volume(ReplayGain(fallbackGain = -6.0)), 0.01f)
    }
}
