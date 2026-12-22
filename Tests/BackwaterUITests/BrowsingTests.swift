import BackwaterKit
import Foundation
import SwiftUI
import Testing
@testable import BackwaterUI

private func date(_ year: Int, _ month: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: year, month: month, day: 10))!
}

@MainActor
@Suite struct RouterTests {
    private let album = Route.album(Album(id: "a", name: "A"))

    @Test func closingTheSearchGoesBackToThePage() {
        let router = Router()
        router.path = [album]
        router.requestSearch()
        #expect(router.path.isEmpty)
        #expect(router.isSearchFocused)
        router.browser.query = "night"
        #expect(router.browser.isShowingResults)
        router.cancelSearch()
        #expect(router.path == [album])
        #expect(router.browser.query.isEmpty)
        #expect(!router.browser.isSearching)
    }

    @Test func aResultKeepsTheSearchBehindIt() {
        let router = Router()
        router.requestSearch()
        router.browser.query = "night"
        router.open(album)
        #expect(!router.isSearchFocused)
        router.searchFieldLeft()
        #expect(router.browser.isShowingResults)
        router.path = []
        #expect(router.browser.query == "night")
        router.open(album)
        router.cancelSearch()
        #expect(router.path == [album])
    }

    @Test func aFilterChosenWhileSearchingShowsTheLibrary() {
        let router = Router()
        router.path = [album]
        router.requestSearch()
        router.toggle(.neverPlayed)
        router.searchFieldLeft()
        #expect(router.path.isEmpty)
        #expect(router.browser.filters == [.neverPlayed])
        router.requestSearch()
        router.cancelSearch()
        #expect(router.browser.filters == [.neverPlayed])
    }

    @Test func theSidebarFollowsTheFilters() {
        let router = Router()
        router.choose(.downloads)
        #expect(router.browser.filters == [.downloaded])
        router.show(.songs)
        #expect(router.sidebar == .downloads)
        router.toggle(.downloaded)
        #expect(router.sidebar == .kind(.songs))
        router.show(.artists)
        #expect(router.sidebar == .kind(.artists))
        router.choose(.kind(.playlists))
        router.choose(.favorites)
        #expect(router.browser.kind == .albums)
    }

    @Test func aWideWindowKeepsThePageUntilThereIsText() {
        let router = Router()
        router.layout = .regular
        let playlist = SidebarItem.playlist(Playlist(id: "p", name: "P"))
        router.choose(playlist)
        router.path = [album]
        router.isNowPlayingPresented = true
        router.requestSearch()
        #expect(router.path == [album])
        #expect(!router.isNowPlayingPresented)
        router.browser.query = "n"
        router.beginSearch()
        #expect(router.path.isEmpty)
        #expect(router.sidebar == .kind(.albums))
        router.browser.query = ""
        router.cancelSearch()
        #expect(router.path == [album])
        #expect(router.sidebar == playlist)
    }

    @Test func forgetsEverythingWithTheAccount() {
        let router = Router()
        router.toggle(.genre("Jazz"))
        router.requestSearch()
        router.browser.query = "night"
        router.open(album)
        router.reset(kind: .artists)
        #expect(router.path.isEmpty)
        #expect(router.browser.filters.isEmpty)
        #expect(router.browser.query.isEmpty)
        #expect(!router.browser.isSearching)
        #expect(router.sidebar == .kind(.artists))
    }

    @Test func ignoresFiltersThatDoNotApply() {
        let router = Router()
        router.toggle(.decade(1990))
        router.show(.playlists)
        #expect(router.browser.activeFilters.isEmpty)
        router.show(.albums)
        #expect(router.browser.activeFilters == [.decade(1990)])
    }
}

@MainActor
@Suite struct HomeLayoutTests {
    private func preferences(_ prepare: (UserDefaults) -> Void = { _ in }) -> Preferences {
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        prepare(defaults)
        return Preferences(defaults: defaults)
    }

    @Test func startsWithPinsAndEveryPart() {
        let layout = HomeLayout()
        #expect(layout.shownRows == [.pinned])
        #expect(layout.shownKinds == [.albums, .artists, .songs, .playlists])
    }

    @Test func survivesOtherVersions() throws {
        let stored = Data("""
        {"rows":[{"name":"mostPlayed","isShown":true},{"name":"someday","isShown":true}],
         "parts":[{"name":"songs","isShown":true},{"name":"albums","isShown":false},{"name":"artists","isShown":false},{"name":"playlists","isShown":false}],"opening":"albums"}
        """.utf8)
        let layout = try JSONDecoder().decode(HomeLayout.self, from: stored)
        #expect(layout.rows.map(\.row) == [.mostPlayed, .pinned, .recentlyPlayed, .rediscover])
        #expect(layout.shownKinds == [.songs])
        #expect(layout.opening == .songs)
        #expect(try JSONDecoder().decode(HomeLayout.self, from: JSONEncoder().encode(layout)) == layout)
    }

    @Test func alwaysKeepsOnePart() {
        var layout = HomeLayout()
        for kind in LibraryKind.allCases { layout.setShown(kind, false) }
        #expect(layout.shownKinds == [.playlists])
        #expect(layout.opening == .playlists)
        layout.setOpening(.artists)
        #expect(layout.shownKinds == [.artists, .playlists])
    }

    @Test func pinningShowsTheRow() {
        var layout = HomeLayout()
        layout.setShown(.pinned, false)
        let pin = Pin(Album(id: "a", name: "A"))
        layout.toggle(pin)
        #expect(layout.shownRows == [.pinned])
        #expect(layout.isPinned(Pin(Album(id: "a", name: "Renamed"))))
        #expect(!layout.isPinned(Pin(Artist(id: "a", name: "A"))))
        layout.toggle(pin)
        #expect(layout.pins.isEmpty)
    }

    @Test func remembersTheLayoutAndTheOldList() {
        #expect(preferences().coverSize == .medium)
        #expect(preferences { $0.set(true, forKey: "albumsAsList") }.coverSize == .list)
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        let first = Preferences(defaults: defaults)
        first.home.toggle(Pin(Playlist(id: "p", name: "P")))
        first.coverSize = .wall
        let second = Preferences(defaults: defaults)
        #expect(second.home == first.home)
        #expect(second.coverSize == .wall)
    }

    @Test func zoomsStepByStep() {
        #expect(CoverSize.medium.zoomed(in: true) == .large)
        #expect(CoverSize.large.zoomed(in: true) == nil)
        #expect(CoverSize.medium.zoomed(in: false) == .small)
        #expect(CoverSize.wall.zoomed(in: false) == nil)
        #expect(CoverSize.list.zoomed(in: true) == nil)
        #expect(CoverSize.allCases.map { $0.columns(width: 353, layout: .compact, needsRoom: false) } == [1, 2, 3, 4, 6])
        #expect(CoverSize.medium.columns(width: 353, layout: .compact, needsRoom: true) == 2)
        #expect(CoverSize.medium.columns(width: 900, layout: .regular, needsRoom: false) == 5)
        #expect(CoverSize.large.columns(width: 0, layout: .regular, needsRoom: false) == 2)
        // With very large text one large cover per line is still a cover, not the plain list.
        let single = CoverSize.large.arrangement(width: 353, layout: .compact, needsRoom: true)
        #expect(single.columns == 1)
        #expect(!single.isList)
        #expect(CoverSize.list.arrangement(width: 353, layout: .compact, needsRoom: false).isList)
    }
}

@Suite struct ListingTests {
    private let albums = (0..<10).map { Album(id: "\($0)", name: "Album \($0)", created: date($0 < 7 ? 2026 : 2025, $0 < 4 ? 12 : 11)) }

    private func covers(_ columns: Int, isDivided: Bool = true) -> Arrangement { Arrangement(columns: columns, isDivided: isDivided) }

    private func listing(columns: Int, isDivided: Bool = true) -> Listing {
        Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: albums), arrangement: covers(columns, isDivided: isDivided))
    }

    @Test func dividesSmallCoversByMonth() {
        let listing = listing(columns: 3)
        // Four, three and three albums below three headings.
        #expect(listing.rows.count == 3 + 2 + 1 + 1)
        #expect(listing.stops.map(\.position) == [0, 3, 5])
        #expect(listing.stop(at: 0) == 0)
        #expect(listing.stop(at: 4) == 1)
        #expect(listing.stop(at: 6) == 2)
    }

    @Test func aSingleColumnOfCoversIsNotTheList() {
        #expect(listing(columns: 1, isDivided: false).rows.allSatisfy { if case .covers = $0.content { true } else { false } })
        let list = Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: albums))
        #expect(!list.rows.contains { if case .covers = $0.content { true } else { false } })
    }

    @Test func keepsLargeCoversTogetherAndStillKnowsTheMonths() {
        let listing = listing(columns: 3, isDivided: false)
        #expect(listing.rows.map(\.albums.count) == [3, 3, 3, 1])
        #expect(listing.stops.map(\.position) == [0, 1, 2])
        #expect(listing.stops.map(\.row) == [listing.rows[0].id, listing.rows[1].id, listing.rows[2].id])
    }

    @Test func findsTheSameAlbumAfterAZoom() throws {
        var listing = listing(columns: 3)
        let visible = listing.rows.map(\.id)
        let album = try #require(listing.album(among: visible, x: 0.5, y: 0.99))
        let revision = listing.revision
        listing.arrange(covers(6))
        #expect(listing.revision != revision)
        let row = try #require(listing.row(showing: album.id))
        #expect(listing.rows[listing.position(of: row)!].albums.contains(album))
        let same = listing.revision
        listing.arrange(covers(6))
        #expect(listing.revision == same)
        #expect(listing.album(among: [], x: 0, y: 0) == nil)
    }

    @Test func hasNoHeadingForEverySingleItem() {
        let few = [0, 5, 8].map { albums[$0] }
        let input = ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: few)
        #expect(Listing(input, arrangement: covers(6)).rows.map(\.albums.count) == [3])
        #expect(Listing(input).rows.count == 3)
        #expect(Listing(input).stops.map(\.position) == [0, 1, 2])
        let songs = ["Alba", "Mare", "Notte"].map { Song(id: $0, title: $0) }
        #expect(Listing(ListingInput(kind: .songs, filters: [], facts: LibraryFacts(), library: [], songs: songs)).rows.count == 3)
    }

    @Test func hasNoHeadingWhenThereIsOnlyOne() {
        let input = ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: Array(albums.prefix(3)))
        #expect(Listing(input, arrangement: covers(3)).stops.isEmpty)
        #expect(Listing(input, arrangement: covers(3)).rows.count == 1)
        #expect(Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: []), arrangement: covers(3)).rows.isEmpty)
    }

    @Test func staysQuickWithManySongs() {
        let songs = (0..<15_000).map { Song(id: "\($0)", title: "Song \(($0 * 7919) % 15_000)", artist: "Artist \($0 % 600)", created: date(2026, 1)) }
        let start = ContinuousClock.now
        let listing = Listing(ListingInput(kind: .songs, filters: [], facts: LibraryFacts(), library: albums, songs: songs))
        print("listing of 15,000 songs: \(ContinuousClock.now - start)")
        #expect(listing.count == 15_000)
        #expect(ContinuousClock.now - start < .seconds(6))
    }
}

@MainActor
@Suite struct LibraryBrowsingTests: AppModelTesting {
    @Test func readsEverySongOnceAndKeepsTheList() async throws {
        let server = try await FakeServer()
        server.update { $0.songCount = 1_730 }
        let model = try await signedIn(server)
        #expect(server.count("search3") == 0)
        await model.library.loadSongs()
        #expect(model.library.songs.count == 1_730)
        #expect(Set(model.library.songs.map(\.id)).count == 1_730)
        #expect(model.library.songsArrived == nil)
        let requests = server.count("search3")
        await model.library.loadSongs()
        #expect(server.count("search3") == requests)

        // A new album changes the library, so the list is read again.
        server.update { $0.albums.append("a3"); $0.songCount = 1_732 }
        await model.sync(.automatic)
        await model.library.loadSongs()
        #expect(model.library.songs.count == 1_732)

        // Without a server the stored list is enough.
        model.library.songs = []
        await model.library.restoreSongs()
        #expect(model.library.songs.count == 1_732)
    }

    @Test func readsOnlyWhatWasPlayedSince() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        await model.library.loadSongs()
        let requests = server.count("search3")
        #expect(Listing(model.listingInput(kind: .songs, filters: [.neverPlayed])).count == 4)

        server.update { $0.played = ["a1": "2026-12-20T10:00:00Z"] }
        await model.sync(.automatic)
        await model.library.loadSongs()
        #expect(server.count("search3") == requests)
        #expect(model.library.songs.filter { $0.playCount == 3 }.map(\.id) == ["a11", "a12"])
        #expect(Listing(model.listingInput(kind: .songs, filters: [.neverPlayed])).count == 2)
        #expect(!model.library.isReadingSongs)

        // Nothing new, nothing asked.
        let albums = server.count("getAlbum")
        await model.library.loadSongs()
        #expect(server.count("getAlbum") == albums)
        await model.library.loadSongs(again: true)
        #expect(server.count("search3") > requests)
    }

    @Test func aHeartDoesNotMakeTheListAgain() async throws {
        let server = try await FakeServer()
        server.update { $0.starredAlbums = ["a1"]; $0.extraArtist = true }
        let model = try await signedIn(server)
        let before = model.listingInput(kind: .albums, filters: [])
        let favorites = model.listingInput(kind: .albums, filters: [.favorites])
        model.library.toggleStar(album: Album(id: "a2", name: "Album a2"))
        #expect(model.listingInput(kind: .albums, filters: []) == before)
        #expect(model.listingInput(kind: .albums, filters: [.favorites]) != favorites)
        #expect(Listing(before).suggestions.contains(.favorites))
        // The server does not list this artist among those with albums.
        #expect(Listing(model.listingInput(kind: .artists, filters: [])).artists.map(\.id) == ["ar1"])
        #expect(Listing(model.listingInput(kind: .artists, filters: [.favorites])).artists.map(\.id) == ["guest"])
    }

    @Test func saysWhenTheSongsDidNotArrive() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        server.update { $0.broken = ["search3"] }
        await model.library.loadSongs()
        #expect(model.library.songsFailed)
        #expect(model.library.songsArrived == nil)
        server.update { $0.broken = [] }
        await model.library.loadSongs()
        #expect(!model.library.songsFailed)
        #expect(model.library.songs.count == 4)
    }

    @Test func listsDownloadsWithTheFilter() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        // The album leaves the server, its download stays.
        server.update { $0.albums = ["a2"] }
        await model.sync(.automatic)
        let all = Listing(model.listingInput(kind: .albums, filters: []))
        #expect(all.albums.map(\.id) == ["a2"])
        #expect(all.suggestions.contains(.downloaded))
        #expect(Listing(model.listingInput(kind: .albums, filters: [.downloaded])).albums.map(\.id) == ["a1"])
        #expect(Listing(model.listingInput(kind: .songs, filters: [.downloaded])).songs.map(\.id) == ["a11", "a12"])
        #expect(server.count("search3") == 0)
    }

    @Test func showsOnlyPinsThatStillExist() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        model.preferences.home.toggle(Pin(Album(id: "a1", name: "Old name")))
        model.preferences.home.toggle(Pin(Album(id: "gone", name: "Gone")))
        #expect(model.pinnedRoutes.map(\.pin.name) == ["Album a1"])
        // An artist who only appears on songs is not in the list of the server.
        model.preferences.home.toggle(Pin(Artist(id: "guest", name: "Guest")))
        #expect(model.pinnedRoutes.map(\.pin.name) == ["Album a1", "Guest"])
        model.preferences.offlineMode = true
        #expect(model.pinnedRoutes.isEmpty)
        model.preferences.offlineMode = false
        await model.signOut()
        #expect(model.preferences.home.pins.isEmpty)
    }

    @Test func surprisesWithAnotherAlbum() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let listing = Listing(model.listingInput(kind: .albums, filters: []))
        await model.surprise(from: listing)
        var last = try #require(model.player.currentSong?.albumId)
        for _ in 0..<4 {
            await model.surprise(from: listing)
            let next = try #require(model.player.currentSong?.albumId)
            #expect(next != last)
            last = next
        }
        model.player.stop()
    }

    @Test func playsFromTheMiddleOfALongList() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let songs = (0..<3_000).map { Song(id: "a1-\($0)", title: "\($0)", suffix: "wav") }
        model.play(from: songs[2_000], in: songs)
        #expect(model.player.currentSong?.id == "a1-2000")
        #expect(model.player.queue.items.count == AppModel.longestQueue)
        model.play(from: songs[1], in: Array(songs.prefix(20)))
        #expect(model.player.currentSong?.id == "a1-1")
        model.player.stop()
    }

    @Test func findsOnTheDeviceFirstAndThenAsksTheServer() async throws {
        let finder = Finder()
        var input = Finder.Input(filters: [], facts: LibraryFacts(), artists: [], albums: [Album(id: "1", name: "Night Ferry", year: 1994)],
                                 playlists: [Playlist(id: "1", name: "Night drive")], songs: [])
        await finder.prepare(input)
        let answer = SearchResults(songs: [Song(id: "9", title: "Nightfall", year: 2020), Song(id: "8", title: "Good night", year: 1991)])
        await finder.find("night") { _ in nil }
        #expect(finder.hits.map(\.name) == ["Night drive", "Night Ferry"])
        await finder.find("night") { _ in answer }
        #expect(finder.hits.map(\.name) == ["Night drive", "Night Ferry", "Nightfall", "Good night"])

        // The same question again, as when coming back from a result, changes nothing and asks nobody.
        await finder.prepare(input)
        await finder.find("night") { _ in
            Issue.record("asked again")
            return nil
        }
        // One letter more keeps what the server already said, even before it answers.
        await finder.find("nightf") { _ in
            #expect(finder.hits.map(\.name) == ["Nightfall"])
            return nil
        }
        #expect(finder.hits.map(\.name) == ["Nightfall"])

        // With a filter also the server's answers are narrowed, and playlists have no year.
        input.filters = [.decade(1990)]
        await finder.prepare(input)
        await finder.find("night") { _ in answer }
        #expect(finder.hits.map(\.name) == ["Night Ferry", "Good night"])
        await finder.find("nothing") { _ in SearchResults() }
        #expect(finder.hits.isEmpty)
        #expect(!finder.isAsking)
    }
}
