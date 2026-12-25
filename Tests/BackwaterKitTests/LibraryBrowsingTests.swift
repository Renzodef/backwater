import Foundation
import Testing
@testable import BackwaterKit

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

private let today = date(2026, 12, 23)

private let albums = [
    Album(id: "old", name: "Old", artist: "Alpha", artistId: "a", playCount: 9, created: date(2025, 3, 1), played: date(2025, 5, 1), year: 1994, genre: "Doom Metal"),
    Album(id: "new", name: "New", artist: "Alpha", artistId: "a", playCount: 2, created: date(2026, 12, 2), played: date(2026, 12, 20), year: 1999, genre: "Doom Metal"),
    Album(id: "silent", name: "Silent", artist: "Beta", artistId: "b", created: date(2026, 12, 9), year: 2021, genre: "Jazz"),
    Album(id: "plain", name: "Plain", artist: "Gamma", artistId: "c", playCount: 4, played: date(2026, 11, 1)),
]

private var facts: LibraryFacts {
    var facts = LibraryFacts(today: today, calendar: calendar)
    facts.downloadedAlbums = ["new"]
    facts.downloadedSongs = ["1"]
    return facts
}

@Suite struct LibraryFilterTests {
    private func ids(_ filters: Set<LibraryFilter>) -> [String] { albums.filtered(by: filters, facts: facts).map(\.id) }

    @Test func showsWhatEachFilterSays() {
        #expect(ids([]).count == 4)
        #expect(ids([.downloaded]) == ["new"])
        #expect(ids([.neverPlayed]) == ["silent"])
        #expect(ids([.notPlayedLately]) == ["old"])
    }

    @Test func addsUpFilters() {
        var facts = facts
        facts.downloadedAlbums = ["new", "silent"]
        #expect(albums.filtered(by: [.downloaded, .neverPlayed], facts: facts).map(\.id) == ["silent"])
        #expect(ids([.downloaded, .neverPlayed]).isEmpty)
    }

    @Test func readsAnArtistFromTheirAlbums() {
        let artists = [Artist(id: "a", name: "Alpha"), Artist(id: "b", name: "Beta"), Artist(id: "c", name: "Gamma"), Artist(id: "d", name: "Delta")]
        func names(_ filters: Set<LibraryFilter>) -> [String] { artists.filtered(by: filters, facts: facts, albums: albums).map(\.name) }
        #expect(names([.neverPlayed]) == ["Beta"])
        #expect(names([.notPlayedLately]).isEmpty)
    }

    @Test func ignoresFiltersThatPlaylistsDoNotHave() {
        var facts = facts
        facts.downloadedPlaylists = ["p2"]
        let playlists = [Playlist(id: "p1", name: "One"), Playlist(id: "p2", name: "Two")]
        #expect(playlists.filtered(by: [.neverPlayed, .notPlayedLately], facts: facts).count == 2)
        #expect(playlists.filtered(by: [.downloaded], facts: facts).map(\.id) == ["p2"])
    }

    @Test func suggestsOnlyFiltersWithSomethingToShow() {
        let all = LibraryFilter.suggestions(albums: albums, facts: facts)
        #expect(all == [.downloaded, .neverPlayed, .notPlayedLately])
        #expect(LibraryFilter.suggestions(albums: [albums[3]], facts: LibraryFacts(today: today, calendar: calendar)).isEmpty)
    }

    @Test func rediscoversTheSameAlbumsAllDay() {
        let quiet = (0..<60).map { (index: Int) in Album(id: "q\(index)", name: "\(index)", playCount: index, played: date(2025, 1, 1)) } + albums
        let first = quiet.rediscovered(facts: facts, limit: 10)
        #expect(first.count == 10)
        #expect(first == quiet.rediscovered(facts: facts, limit: 10))
        #expect(!first.contains { $0.id == "new" })
        #expect(first.allSatisfy { ($0.playCount ?? 0) >= 30 })
    }

    @Test func keepsFactsEqualDuringTheDay() {
        #expect(LibraryFacts(today: today, calendar: calendar) == LibraryFacts(today: today.addingTimeInterval(3600), calendar: calendar))
    }
}

@Suite struct LibraryGroupTests {
    @Test func groupsArrivalsByMonth() {
        let sorted = albums.sorted(by: SortChoice(key: .dateAdded, ascending: false))
        let groups = LibraryGroups.albums(sorted, by: .dateAdded, calendar: calendar)
        #expect(groups.map(\.title) == [.month(year: 2026, month: 12), .month(year: 2025, month: 3), .unknownDate])
        #expect(groups[0].items.map(\.id) == ["silent", "new"])
        #expect(groups.allSatisfy { $0.title?.mark == nil })
    }

    @Test func groupsByLetterYearAndPlays() {
        let titles = LibraryGroups.albums(albums.sorted(by: SortChoice(key: .title, ascending: true)), by: .title)
        #expect(titles.map(\.title) == [.letter("N"), .letter("O"), .letter("P"), .letter("S")])
        #expect(titles.compactMap(\.title?.mark) == ["N", "O", "P", "S"])
        let years = LibraryGroups.albums(albums.sorted(by: SortChoice(key: .year, ascending: false)), by: .year)
        #expect(years.map(\.title) == [.year(2021), .year(1999), .year(1994), .unknownDate])
        #expect(years.map(\.title?.mark) == ["2021", "1999", "1994", nil])
        let plays = LibraryGroups.albums(albums, by: .playCount)
        #expect(plays.count == 1 && plays[0].title == nil)
    }
}

@Suite struct LibraryOrderTests {
    @Test func artistsFollowTheirNewestAlbum() {
        var split = Album(id: "split", name: "Split", artist: "Beta", artistId: "b", created: date(2026, 12, 20))
        split.artists = [.init(id: "b"), .init(id: "d")]
        let arrivals = (albums + [split]).arrivals
        #expect(arrivals == ["a": date(2026, 12, 2), "b": date(2026, 12, 20), "d": date(2026, 12, 20)])
        let artists = ["a", "b", "c", "d"].map { Artist(id: $0, name: "Name \($0)") }
        let newest = artists.sorted(by: SortChoice(key: .dateAdded, ascending: false), arrivals: arrivals)
        #expect(newest.map(\.id) == ["b", "d", "a", "c"])
        // Without a date they stay at the end in both directions.
        #expect(artists.sorted(by: SortChoice(key: .dateAdded, ascending: true), arrivals: arrivals).map(\.id) == ["a", "b", "d", "c"])
        let groups = LibraryGroups.artists(newest, by: .dateAdded, arrivals: arrivals, calendar: calendar)
        #expect(groups.map(\.title) == [.month(year: 2026, month: 12), .unknownDate])
    }

    @Test func playlistsByNameChangeAndLength() {
        let playlists = [
            Playlist(id: "1", name: "The road", songCount: 4, changed: date(2026, 1, 1)),
            Playlist(id: "2", name: "Alba", songCount: 30, changed: date(2025, 1, 1)),
            Playlist(id: "3", name: "Night 10"),
            Playlist(id: "4", name: "Night 9", songCount: 4, changed: date(2026, 6, 1)),
        ]
        func ids(_ key: PlaylistSortKey, _ ascending: Bool) -> [String] { playlists.sorted(by: SortChoice(key: key, ascending: ascending)).map(\.id) }
        #expect(ids(.name, true) == ["2", "4", "3", "1"])
        #expect(ids(.lastChanged, false) == ["4", "1", "2", "3"])
        #expect(ids(.songCount, false) == ["2", "4", "1", "3"])
        #expect(ids(.songCount, true).first == "3")
    }
}

@Suite struct SearchIndexTests {
    private let index = SearchIndex(
        artists: [Artist(id: "1", name: "Kōri Ensemble"), Artist(id: "2", name: "Night Choir"), Artist(id: "3", name: "AC/DC")],
        albums: [Album(id: "1", name: "Night Ferry", artist: "Kōri Ensemble"), Album(id: "2", name: "Goodnight", artist: "Brask"), Album(id: "3", name: "Back in Black", artist: "AC/DC")],
        playlists: [Playlist(id: "1", name: "Strada di notte")],
        songs: [Song(id: "1", title: "Notturno", artist: "Marea"), Song(id: "2", title: "Notte", artist: "Levante", playCount: 5)]
    )

    private func names(_ text: String) -> [String] { index.hits(for: text).map(\.name) }

    @Test func putsTheClosestNameFirst() {
        #expect(names("night") == ["Night Choir", "Night Ferry", "Goodnight"])
        #expect(names("notte") == ["Notte", "Strada di notte"])
        #expect(names("nott") == ["Notte", "Notturno", "Strada di notte"])
    }

    @Test func ignoresAccentsCaseAndSigns() {
        #expect(names("KORI").first == "Kōri Ensemble")
        #expect(names("ac/dc") == ["AC/DC", "Back in Black"])
        #expect(names("ac dc back") == ["Back in Black"])
    }

    @Test func combinesTitleAndArtist() {
        #expect(names("kori ferry") == ["Night Ferry"])
        #expect(names("   ").isEmpty)
        #expect(names("nothing like this").isEmpty)
    }

    @Test func addsTheServersAnswersWithoutRepeating() {
        let extra = SearchResults(songs: [Song(id: "2", title: "Notte"), Song(id: "9", title: "Buonanotte"), Song(id: "8", title: "Aliases")])
        #expect(index.hits(for: "notte", extra: extra).map(\.name) == ["Notte", "Strada di notte", "Buonanotte", "Aliases"])
    }

    @Test func highlightsTheStartOfAWord() {
        let name = "Annotte notte"
        #expect(SearchIndex.highlight("NOTTE", in: name).map { name.distance(from: name.startIndex, to: $0.lowerBound) } == .some(8))
        #expect(SearchIndex.highlight("kori", in: "Kōri").map { String("Kōri"[$0]) } == "Kōri")
        #expect(SearchIndex.highlight("x", in: name) == nil)
    }

    @Test func keepsUpWithALargeLibrary() {
        let songs = (0..<15_000).map { Song(id: "\($0)", title: "Song number \($0)", artist: "Artist \($0 % 600)") }
        let index = SearchIndex(songs: songs)
        let start = ContinuousClock.now
        #expect(index.hits(for: "number 14").count == 40)
        #expect(ContinuousClock.now - start < .seconds(3))
    }
}
