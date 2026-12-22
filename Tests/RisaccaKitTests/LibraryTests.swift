import Foundation
import Testing
@testable import RisaccaKit

@Suite struct LibraryTests {
    private let albums = [
        Album(id: "1", name: "The Wall", artist: "Pink Floyd", playCount: 4, created: Date(timeIntervalSince1970: 300), year: 1979),
        Album(id: "2", name: "Ænima", artist: "Tool", created: Date(timeIntervalSince1970: 100), year: 1996),
        Album(id: "3", name: "Il mondo nuovo", artist: "Il Teatro degli Orrori", playCount: 9, year: 0),
        Album(id: "4", name: "Album 10", artist: "Zed", created: Date(timeIntervalSince1970: 200), year: 2001),
        Album(id: "5", name: "Album 2", artist: "Zed", year: 2001),
    ]

    @Test func titleSortIgnoresArticlesDiacriticsAndUsesNaturalNumbers() {
        let sorted = albums.sorted(by: SortChoice(key: .title, ascending: true)).map(\.name)
        #expect(sorted == ["Ænima", "Album 2", "Album 10", "Il mondo nuovo", "The Wall"])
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

    @Test func artistSortAndSections() {
        let artists = [Artist(id: "a", name: "Élan"), Artist(id: "b", name: "The Cure"), Artist(id: "c", name: "2Pac"), Artist(id: "d", name: "Björk")]
        #expect(artists.sorted(by: SortChoice(key: .name, ascending: true)).map(\.name) == ["2Pac", "Björk", "The Cure", "Élan"])
        #expect(artists.map { LibrarySort.sectionTitle($0.name) } == ["E", "C", "#", "B"])
    }

    @Test func downloadIndexRebuildsOfflineLibrary() throws {
        var index = DownloadIndex()
        let early = Date(timeIntervalSince1970: 10)
        let late = Date(timeIntervalSince1970: 20)
        index.add(DownloadedSong(song: Song(id: "s2", title: "Two", album: "Kodama", albumId: "al1", artist: "Alcest", artistId: "a1", track: 2, coverArt: "c1", duration: 100), fileName: "s2.flac", bytes: 200, addedAt: early))
        index.add(DownloadedSong(song: Song(id: "s1", title: "One", album: "Kodama", albumId: "al1", artist: "Alcest", artistId: "a1", track: 1, coverArt: "c1", duration: 50), fileName: "s1.flac", bytes: 100, addedAt: late))
        index.add(DownloadedSong(song: Song(id: "s3", title: "Solo", album: "Other", albumId: "al2", artist: "Björk", artistId: "a2"), fileName: "s3.mp3", bytes: 50, addedAt: early))
        #expect(index.totalBytes == 350)
        #expect(index.contains("s1"))
        #expect(index.songs(inAlbum: "al1").map(\.id) == ["s1", "s2"])
        let albums = index.albums
        #expect(albums.map(\.id) == ["al1", "al2"])
        #expect(albums[0].songCount == 2)
        #expect(albums[0].duration == 150)
        #expect(index.artists.map(\.name) == ["Alcest", "Björk"])
        index.pin(Album(id: "al1", name: "Kodama (Deluxe)", artist: "Alcest", artistId: "a1", year: 2016))
        #expect(index.albums[0].name == "Kodama (Deluxe)")
        #expect(index.albums[0].songCount == 2)
        let data = try RisaccaCoding.encoder().encode(index)
        #expect(try RisaccaCoding.decoder().decode(DownloadIndex.self, from: data) == index)
        index.remove(songID: "s3")
        #expect(index.albums.map(\.id) == ["al1"])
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
        let directory = FileManager.default.temporaryDirectory.appending(path: "risacca-tests-\(UUID().uuidString)")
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
