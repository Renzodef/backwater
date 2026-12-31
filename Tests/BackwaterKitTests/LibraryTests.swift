import Foundation
import Testing
@testable import BackwaterKit

@Suite struct LibraryTests {
    private let albums = [
        Album(id: "1", name: "The Weir", artist: "Pale Fjord", playCount: 4, created: Date(timeIntervalSince1970: 300), year: 1979),
        Album(id: "2", name: "Æther", artist: "Tide", created: Date(timeIntervalSince1970: 100), year: 1996),
        Album(id: "3", name: "Il molo nuovo", artist: "Il Teatro delle Maree", playCount: 9, year: 0),
        Album(id: "4", name: "Album 10", artist: "Zed", created: Date(timeIntervalSince1970: 200), year: 2001),
        Album(id: "5", name: "Album 2", artist: "Zed", year: 2001),
    ]

    @Test func titleSortIgnoresArticlesDiacriticsAndUsesNaturalNumbers() {
        let sorted = albums.sorted(by: SortChoice(key: .title, ascending: true)).map(\.name)
        #expect(sorted == ["Æther", "Album 2", "Album 10", "Il molo nuovo", "The Weir"])
    }

    @Test func missingValuesGoLastInBothDirections() {
        let newest = albums.sorted(by: SortChoice(key: .dateAdded, ascending: false)).map(\.id)
        let oldest = albums.sorted(by: SortChoice(key: .dateAdded, ascending: true)).map(\.id)
        #expect(newest == ["1", "4", "2", "5", "3"])
        #expect(oldest == ["2", "4", "1", "5", "3"])
        let byYear = albums.sorted(by: SortChoice(key: .year, ascending: true)).map(\.id)
        #expect(byYear == ["1", "2", "5", "4", "3"])
        let mostPlayed = albums.sorted(by: SortChoice(key: .playCount, ascending: false)).map(\.id)
        #expect(Array(mostPlayed.prefix(2)) == ["3", "1"])
    }

    @Test func songsOfAPlaylistKeepTheirAlbumsTogether() {
        let songs = [
            Song(id: "1", title: "Zinc", album: "The Weir", albumId: "w", artist: "Pale Fjord", track: 10, year: 1979),
            Song(id: "2", title: "The Barge", album: "Æther", albumId: "a", artist: "Tide", track: 2),
            Song(id: "3", title: "Mist", album: "The Weir", albumId: "w", artist: "Pale Fjord", track: 9, year: 1979),
            Song(id: "4", title: "Anchor", album: "The Weir", albumId: "w", artist: "Pale Fjord", track: 1, discNumber: 2, year: 1979),
            Song(id: "5", title: "Écluse", album: "Harbour", albumId: "h", artist: "Pale Fjord", track: 5, year: 1984),
            Song(id: "6", title: "Untitled", album: "Æther", albumId: "a", track: 1),
        ]
        func ids(_ key: SongSortKey, _ ascending: Bool) -> String {
            LibrarySort.songs(songs, by: SortChoice(key: key, ascending: ascending)) { $0 }.map(\.id).joined()
        }
        #expect(ids(.playlist, true) == "123456")
        #expect(ids(.playlist, false) == "654321")
        #expect(ids(.dateAdded, false) == "123456")
        #expect(ids(.dateAdded, true) == "654321")
        #expect(ids(.title, true) == "425361")
        #expect(ids(.artist, true) == "531426")
        #expect(ids(.artist, false) == "253146")
        #expect(ids(.album, true) == "625314")
        #expect(ids(.year, true) == "314562")
        #expect(ids(.year, false) == "531462")
    }

    @Test func artistSortAndSections() {
        let artists = [Artist(id: "a", name: "Élan"), Artist(id: "b", name: "The Cove"), Artist(id: "c", name: "4 Venti"), Artist(id: "d", name: "Bölge")]
        #expect(artists.sorted(by: SortChoice(key: .name, ascending: true)).map(\.name) == ["4 Venti", "Bölge", "The Cove", "Élan"])
        #expect(artists.map { LibrarySort.sectionTitle($0.name) } == ["E", "C", "#", "B"])
    }

    @Test func downloadIndexRebuildsOfflineLibrary() throws {
        var index = DownloadIndex()
        let early = Date(timeIntervalSince1970: 10)
        let late = Date(timeIntervalSince1970: 20)
        index.add(DownloadedSong(song: Song(id: "s2", title: "Two", album: "Kelp", albumId: "al1", artist: "Ardesia", artistId: "a1", track: 2, coverArt: "c1", duration: 100), fileName: "s2.flac", bytes: 200, addedAt: early))
        index.add(DownloadedSong(song: Song(id: "s1", title: "One", album: "Kelp", albumId: "al1", artist: "Ardesia", artistId: "a1", track: 1, coverArt: "c1", duration: 50), fileName: "s1.flac", bytes: 100, addedAt: late))
        index.add(DownloadedSong(song: Song(id: "s3", title: "Solo", album: "Other", albumId: "al2", artist: "Bölge", artistId: "a2"), fileName: "s3.mp3", bytes: 50, addedAt: early))
        #expect(index.totalBytes == 350)
        #expect(index.contains("s1"))
        #expect(index.songs(inAlbum: "al1").map(\.id) == ["s1", "s2"])
        let albums = index.albums
        #expect(albums.map(\.id) == ["al1", "al2"])
        #expect(albums[0].songCount == 2)
        #expect(albums[0].duration == 150)
        #expect(index.artists.map(\.name) == ["Ardesia", "Bölge"])
        index.pin(Album(id: "al1", name: "Kelp (Deluxe)", artist: "Ardesia", artistId: "a1", year: 2016))
        #expect(index.albums[0].name == "Kelp (Deluxe)")
        #expect(index.albums[0].songCount == 2)
        let data = try BackwaterCoding.encoder().encode(index)
        #expect(try BackwaterCoding.decoder().decode(DownloadIndex.self, from: data) == index)
        index.remove(songID: "s3")
        #expect(index.albums.map(\.id) == ["al1"])
    }

    @Test func whatIsLeftOfAnAlbumIsStillThatAlbum() throws {
        func entry(_ id: String, album: String, at seconds: Double) -> DownloadedSong {
            DownloadedSong(song: Song(id: id, title: id, album: "As on the song", albumId: album, artist: "Guest", artistId: "g1"), fileName: id, bytes: 1,
                           addedAt: Date(timeIntervalSince1970: seconds))
        }
        var index = DownloadIndex()
        index.add(entry("s1", album: "al1", at: 10))
        index.add(entry("s2", album: "al1", at: 30))
        index.add(entry("s3", album: "al2", at: 20))
        #expect(index.unknownAlbums == ["al1", "al2"])
        index.pin(Album(id: "al1", name: "Kelp", artist: "Ardesia", artistId: "a1", sortName: "kelp"))
        let foam = Album(id: "al2", name: "As on the song", artist: "Bölge", artistId: "a2", created: Date(timeIntervalSince1970: 99))
        var hasChanged = index.describe([foam, Album(id: "al3", name: "Not here")])
        #expect(hasChanged)
        hasChanged = index.describe([foam])
        #expect(!hasChanged)
        #expect(index.unknownAlbums.isEmpty)
        let before = index.albums
        #expect(before.map(\.id) == ["al1", "al2"])
        #expect(before[1].artist == "Bölge" && before[1].created == Date(timeIntervalSince1970: 20))

        // Names that are corrected on the server change here too. The same number on another server means nothing.
        var corrected = index
        hasChanged = corrected.describe([Album(id: "al1", name: "Kelp Forest", artistId: "a1", songCount: 9), Album(id: "al2", name: "Foam", artistId: "a2")])
        #expect(hasChanged)
        #expect(corrected.albums.map(\.name) == ["Kelp Forest", "Foam"])
        #expect(corrected.pinnedAlbums["al1"]?.songCount == 9)
        hasChanged = corrected.describe([Album(id: "al1", name: "Something else", artistId: "x")])
        #expect(!hasChanged)

        index.unpinAlbum("al1")
        index.remove(songID: "s2")
        index.forgetEmptyAlbums()
        let data = try BackwaterCoding.encoder().encode(index)
        #expect(try BackwaterCoding.decoder().decode(DownloadIndex.self, from: data) == index)
        var left = before[0]
        left.songCount = 1
        #expect(index.albums == [left, before[1]])

        // Once it is all gone, it does not come back with its old date.
        index.remove(songID: "s1")
        index.forgetEmptyAlbums()
        #expect(index.albums.map(\.id) == ["al2"])
        index.add(entry("s1", album: "al1", at: 40))
        #expect(index.unknownAlbums == ["al1"])
    }

    @Test func anAlbumIsCompleteWhenEverySongIsHere() {
        var index = DownloadIndex()
        for id in ["s1", "s2"] { index.add(DownloadedSong(song: Song(id: id, title: id, album: "Kelp", albumId: "al1"), fileName: id, bytes: 1)) }
        // How many songs it has is not known yet.
        #expect(index.completeAlbums.isEmpty)
        _ = index.describe([Album(id: "al1", name: "Kelp", songCount: 2)])
        #expect(index.completeAlbums == ["al1"])
        index.pin(Album(id: "al1", name: "Kelp", songCount: 2))
        #expect(index.completeAlbums == ["al1"])
        // Later the server has one more.
        _ = index.describe([Album(id: "al1", name: "Kelp", songCount: 3)])
        #expect(index.completeAlbums.isEmpty)
        index.unpinAlbum("al1")
        index.add(DownloadedSong(song: Song(id: "s3", title: "s3", album: "Kelp", albumId: "al1"), fileName: "s3", bytes: 1))
        #expect(index.completeAlbums == ["al1"])
        index.remove(songID: "s1")
        #expect(index.completeAlbums.isEmpty)
    }

    @Test func theSongsDecideWhereTheServerCountsReplacedFiles() throws {
        var index = DownloadIndex()
        func album(_ count: Int) -> Album { Album(id: "al1", name: "Kelp", songCount: count) }
        func songs(_ ids: [String]) -> [Song] { ids.map { Song(id: $0, title: $0, album: "Kelp", albumId: "al1") } }
        func learn(_ count: Int, _ ids: [String], name: String = "Kelp") -> Bool {
            index.learn(AlbumDetail(album: Album(id: "al1", name: name, songCount: count), songs: songs(ids)))
        }
        func add(_ ids: [String]) {
            for song in songs(ids) { index.add(DownloadedSong(song: song, fileName: song.id, bytes: 1, addedAt: Date(timeIntervalSince1970: 10))) }
        }
        // Nothing of it is wanted, so nobody needs to know.
        #expect(!learn(4, ["s1", "s2"]))

        index.pin(AlbumDetail(album: album(4), songs: songs(["s1", "s2"])))
        add(["s1"])
        #expect(index.completeAlbums.isEmpty && index.unclearAlbums.isEmpty)
        add(["s2"])
        #expect(index.completeAlbums == ["al1"])
        #expect(try BackwaterCoding.decoder().decode(DownloadIndex.self, from: BackwaterCoding.encoder().encode(index)) == index)

        // The server has forgotten the old files. The songs are the same.
        _ = index.describe([album(2)])
        #expect(index.completeAlbums == ["al1"] && index.unclearAlbums == ["al1"])
        #expect(learn(2, ["s1", "s2"]))
        #expect(index.completeAlbums == ["al1"] && index.unclearAlbums.isEmpty)

        // Now the files here are the ones that were replaced.
        #expect(learn(2, ["s3", "s4"]))
        #expect(index.completeAlbums.isEmpty)
        // Something else on another server.
        #expect(!learn(2, ["s1"], name: "Moss"))
    }

    @Test func findsDownloadsWhoseNumberLeavesOpenWhetherTheyAreComplete() {
        var index = DownloadIndex()
        for id in ["s1", "s2"] { index.add(DownloadedSong(song: Song(id: id, title: id, album: "Kelp", albumId: "al1"), fileName: id, bytes: 1)) }
        // As an earlier version left it.
        index.pin(Album(id: "al1", name: "Kelp", songCount: 4))
        #expect(index.completeAlbums.isEmpty && index.unclearAlbums == ["al1"])
        _ = index.learn(AlbumDetail(album: Album(id: "al1", name: "Kelp", songCount: 4), songs: index.allSongs))
        #expect(index.completeAlbums == ["al1"] && index.unclearAlbums.isEmpty)
        index.pin(Album(id: "al2", name: "Moss", songCount: 3))
        #expect(index.unclearAlbums.isEmpty)

        // Nobody wanted these as a whole. A single song of many is no reason to ask.
        for id in ["al3", "al4"] {
            index.add(DownloadedSong(song: Song(id: id + "s", title: id, album: id, albumId: id), fileName: id, bytes: 1))
        }
        _ = index.describe([Album(id: "al3", name: "al3", songCount: 2), Album(id: "al4", name: "al4", songCount: 9)])
        #expect(index.unclearAlbums == ["al3"])
    }

    @Test func downloadedPlaylistsKeepTheirSongOrderOffline() throws {
        var index = DownloadIndex()
        index.pin(Playlist(id: "p1", name: "Low tide"), songIDs: ["s2", "s1", "s9"])
        #expect(index.playlistDetail(id: "p1")?.songs.isEmpty == true)
        #expect(!index.isComplete(playlistID: "p1"))
        index.add(DownloadedSong(song: Song(id: "s1", title: "One"), fileName: "s1.mp3", bytes: 1, addedAt: Date(timeIntervalSince1970: 10)))
        index.add(DownloadedSong(song: Song(id: "s2", title: "Two"), fileName: "s2.mp3", bytes: 1, addedAt: Date(timeIntervalSince1970: 10)))
        #expect(index.playlistDetail(id: "p1")?.songs.map(\.id) == ["s2", "s1"])
        #expect(!index.isComplete(playlistID: "p1"))
        index.add(DownloadedSong(song: Song(id: "s9", title: "Nine"), fileName: "s9.mp3", bytes: 1, addedAt: Date(timeIntervalSince1970: 10)))
        #expect(index.isComplete(playlistID: "p1"))
        let data = try BackwaterCoding.encoder().encode(index)
        #expect(try BackwaterCoding.decoder().decode(DownloadIndex.self, from: data) == index)
        let legacy = Data(#"{"songs":{},"pinnedAlbums":{},"pinnedPlaylists":{}}"#.utf8)
        #expect(try BackwaterCoding.decoder().decode(DownloadIndex.self, from: legacy) == DownloadIndex())
        index.unpinPlaylist("p1")
        #expect(index.playlistDetail(id: "p1") == nil)
    }

    @Test func pendingActionsKeepOnlyLatestStarPerItem() {
        var pending = PendingActions()
        pending.add(.star(.song("s1"), true))
        pending.add(.star(.album("al1"), true))
        pending.add(.star(.song("s1"), false))
        #expect(pending.items == [.star(.album("al1"), true), .star(.song("s1"), false)])
        #expect(pending.removeFirst() == .star(.album("al1"), true))
    }

    @Test func diskCacheRoundTripsValues() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "backwater-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DiskCache(directory: directory)
        await cache.store([Album(id: "1", name: "A")], for: "albums/all?x=1")
        #expect(await cache.value([Album].self, for: "albums/all?x=1")?.first?.name == "A")
        #expect(await cache.value([Album].self, for: "albums/all?x=2") == nil)
        #expect(await cache.size() > 0)
        await cache.removeAll()
        #expect(await cache.value([Album].self, for: "albums/all?x=1") == nil)
    }

    @Test func formatsDurations() {
        #expect(Formatting.duration(0) == "0:00")
        #expect(Formatting.duration(65) == "1:05")
        #expect(Formatting.duration(3725) == "1:02:05")
        #expect(Formatting.duration(TimeInterval.nan) == "0:00")
    }

    @Test func parsesSubsonicDates() {
        #expect(SubsonicDates.parse("2024-03-10T02:19:35.784818075Z") == SubsonicDates.parse("2024-03-10T02:19:35Z"))
        #expect(SubsonicDates.parse("2024-03-10T02:19:35") != nil)
        #expect(SubsonicDates.parse("2024-03-10T04:19:35.5+02:00") == SubsonicDates.parse("2024-03-10T02:19:35Z"))
        #expect(SubsonicDates.parse("soon") == nil)
    }
}
