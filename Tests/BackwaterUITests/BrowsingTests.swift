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

    @Test func clearingTheTextStaysInTheSearch() {
        let router = Router()
        router.path = [album]
        router.requestSearch()
        #expect(!router.canClearSearch)
        router.browser.query = "night"
        // The results were scrolled, so the keyboard is away.
        router.isSearchFocused = false
        router.searchFieldLeft()
        #expect(router.canClearSearch)
        router.clearSearch()
        #expect(router.browser.query.isEmpty)
        #expect(router.browser.isSearching)
        #expect(router.isSearchFocused)
        // Nothing is left to clear, so the next press closes.
        #expect(!router.canClearSearch)
        router.cancelSearch()
        #expect(router.path == [album])
    }

    @Test func aPageOpenedFromAResultIsNotCleared() {
        let router = Router()
        router.requestSearch()
        router.browser.query = "night"
        router.open(album)
        #expect(!router.canClearSearch)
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

    @Test func forgetsEverythingWithTheAccount() {
        let router = Router()
        router.toggle(.neverPlayed)
        router.requestSearch()
        router.browser.query = "night"
        router.open(album)
        router.reset(kind: .artists)
        #expect(router.path.isEmpty)
        #expect(router.browser.filters.isEmpty)
        #expect(router.browser.query.isEmpty)
        #expect(!router.browser.isSearching)
        #expect(router.browser.kind == .artists)
    }

    @Test func ignoresFiltersThatDoNotApply() {
        let router = Router()
        router.toggle(.neverPlayed)
        router.show(.playlists)
        #expect(router.browser.activeFilters.isEmpty)
        router.show(.albums)
        #expect(router.browser.activeFilters == [.neverPlayed])
    }
}

@MainActor
@Suite struct PreferencesTests {
    private func preferences(_ prepare: (UserDefaults) -> Void = { _ in }) -> Preferences {
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        prepare(defaults)
        return Preferences(defaults: defaults)
    }

    @Test func forgetsTheRowsArrangedByHand() {
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        defaults.set(Data("{}".utf8), forKey: "homeLayout")
        _ = Preferences(defaults: defaults)
        #expect(defaults.object(forKey: "homeLayout") == nil)
    }

    @Test func keepsTheEqualizer() {
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        let first = Preferences(defaults: defaults)
        #expect(first.equalizer.preset == .off)
        first.equalizer.setGain(4, at: 2)
        first.equalizer.preset = .warm
        var kept = Preferences(defaults: defaults).equalizer
        #expect(kept.preset == .warm)
        kept.preset = .custom
        #expect(kept.gains[2] == 4)
        defaults.set(Data("nonsense".utf8), forKey: "equalizer")
        #expect(Preferences(defaults: defaults).equalizer.preset == .off)
    }

    @Test func movesTheWordsOfSingleSongs() {
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        defaults.set(1.5, forKey: "lyricsOffset")
        let song = Song(id: "s", title: "S")
        let first = Preferences(defaults: defaults)
        #expect(defaults.object(forKey: "lyricsOffset") == nil)
        #expect(first.lyricsOffset(for: song) == 0)
        for _ in 0..<3 { first.setLyricsOffset(first.lyricsOffset(for: song) - 0.1, for: song) }
        #expect(first.lyricsOffset(for: song) == -0.3)
        #expect(Preferences(defaults: defaults).lyricsOffset(for: song) == -0.3)
        #expect(first.lyricsOffset(for: Song(id: "t", title: "T")) == 0)
        first.setLyricsOffset(99, for: song)
        #expect(first.lyricsOffset(for: song) == 10)
        for _ in 0..<100 { first.setLyricsOffset(first.lyricsOffset(for: song) - 0.1, for: song) }
        #expect(first.lyricsOffset(for: song) == 0)
        let playlist = Playlist(id: "p", name: "P")
        first.setOrder(SortChoice(key: .artist, ascending: false), of: playlist)
        #expect(Preferences(defaults: defaults).order(of: playlist) == SortChoice(key: .artist, ascending: false))
        first.setOrder(playlist.ownOrder, of: playlist)
        #expect(Preferences(defaults: defaults).order(of: playlist) == playlist.ownOrder)
        #expect(defaults.dictionary(forKey: "lyricsOffsets")?.isEmpty == true)
    }

    @Test func keepsWhatIsKnownAboutConverting() {
        #expect(preferences().serverConverts == nil)
        #expect(preferences { $0.set(Date(), forKey: "conversionRefused") }.serverConverts == false)
        #expect(preferences { $0.set(Date(), forKey: "conversionRefused"); $0.set(true, forKey: "serverConverts") }.serverConverts == true)
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        let first = Preferences(defaults: defaults)
        first.serverConverts = false
        first.conversionChecked = Date()
        #expect(Preferences(defaults: defaults).serverConverts == false)
        #expect(Preferences(defaults: defaults).conversionChecked != nil)
        first.forgetConversion()
        #expect(Preferences(defaults: defaults).serverConverts == nil)
    }

    @Test func opensWhereItWasLeft() {
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        let first = Preferences(defaults: defaults)
        #expect(first.libraryKind == .albums)
        first.libraryKind = .artists
        #expect(Preferences(defaults: defaults).libraryKind == .artists)
        #expect(preferences { $0.set("songs", forKey: "libraryKind") }.libraryKind == .albums)
    }

    @Test func evenVolumeIsOnForThoseWhoHadChosenOne() {
        #expect(!preferences().evenVolume)
        #expect(!preferences { $0.set("off", forKey: "leveling") }.evenVolume)
        #expect(preferences { $0.set("song", forKey: "leveling") }.evenVolume)
        #expect(preferences { $0.set("album", forKey: "leveling") }.evenVolume)
        #expect(!preferences { $0.set("album", forKey: "leveling"); $0.set(false, forKey: "evenVolume") }.evenVolume)
    }

    @Test func remembersTheCoverSizeAndTheOldList() {
        #expect(preferences().coverSize == .medium)
        #expect(preferences { $0.set(true, forKey: "albumsAsList") }.coverSize == .list)
        let defaults = UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!
        let first = Preferences(defaults: defaults)
        first.coverSize = .wall
        #expect(Preferences(defaults: defaults).coverSize == .wall)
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
        let artists = ["Alba", "Mare", "Notte"].map { Artist(id: $0, name: $0) }
        #expect(Listing(ListingInput(kind: .artists, filters: [], facts: LibraryFacts(), library: [], artists: artists)).rows.count == 3)
    }

    @Test func hasNoHeadingWhenThereIsOnlyOne() {
        let input = ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: Array(albums.prefix(3)))
        #expect(Listing(input, arrangement: covers(3)).stops.isEmpty)
        #expect(Listing(input, arrangement: covers(3)).rows.count == 1)
        #expect(Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: []), arrangement: covers(3)).rows.isEmpty)
    }

    @Test func fitsTheSectionsAndRowsACarAllows() {
        let list = Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: albums))
        // Four, three and three albums below three headings.
        #expect(list.sections(atMost: 10, items: 100).map(\.rows.count) == [4, 3, 3])
        #expect(list.sections(atMost: 2, items: 100).map(\.rows.count) == [4, 6])
        #expect(list.sections(atMost: 10, items: 5).map(\.rows.count) == [4, 1])
        #expect(list.sections(atMost: 10, items: 4).map(\.rows.count) == [4])
        #expect(list.sections(atMost: 10, items: 100).allSatisfy { $0.title != nil })
        let plain = Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: Array(albums.prefix(2))))
        #expect(plain.sections(atMost: 10, items: 100).map(\.rows.count) == [2])
        #expect(Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: [])).sections(atMost: 10, items: 100).isEmpty)
    }

    @Test func staysQuickWithManyAlbums() {
        let albums = (0..<15_000).map { Album(id: "\($0)", name: "Album \(($0 * 7919) % 15_000)", artist: "Artist \($0 % 600)", created: date(2026, 1)) }
        let start = ContinuousClock.now
        let listing = Listing(ListingInput(kind: .albums, filters: [], facts: LibraryFacts(), library: albums, albums: albums))
        print("listing of 15,000 albums: \(ContinuousClock.now - start)")
        #expect(listing.count == 15_000)
        #expect(ContinuousClock.now - start < .seconds(6))
    }
}

@MainActor
@Suite struct LibraryBrowsingTests: AppModelTesting {
    @Test func aHeartDoesNotMakeTheListAgain() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let before = LibraryKind.allCases.filter { $0 != .playlists }.map { model.listingInput(kind: $0, filters: []) }
        model.library.toggleStar(song: Song(id: "a11", title: "Song", albumId: "a1"))
        #expect(LibraryKind.allCases.filter { $0 != .playlists }.map { model.listingInput(kind: $0, filters: []) } == before)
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
        #expect(server.count("search3") == 0)
    }

    @Test func anOrderNeedsTwoPlaylistsBesidesFavorites() {
        let model = AppModel.preview(playing: false)
        model.library.playlists = [Playlist(id: "1", name: "Night", songCount: 3)]
        #expect(model.orderTitle(for: .playlists) == nil)
        model.library.playlists.append(Playlist(id: "2", name: "Alba", songCount: 9))
        #expect(model.orderTitle(for: .playlists) != nil)
        #expect(model.visiblePlaylists.map(\.id) == [Playlist.favoritesID, "2", "1"])
        model.preferences.playlistSort = SortChoice(key: .songCount, ascending: true)
        #expect(model.visiblePlaylists.map(\.id) == [Playlist.favoritesID, "1", "2"])
        let listing = Listing(model.listingInput(kind: .playlists, filters: []))
        #expect(listing.playlists.map(\.id) == [Playlist.favoritesID, "1", "2"])
    }

    @Test func filtersInUseCanAlwaysBeTakenOff() {
        let router = Router()
        router.browser.suggestions = [.downloaded]
        router.toggle(.notPlayedLately)
        #expect(router.browser.usefulFilters == [.downloaded, .notPlayedLately])
        router.toggle(.notPlayedLately)
        #expect(router.browser.usefulFilters == [.downloaded])
    }

    @Test func artistsWithoutAPictureShowAnAlbum() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let artist = try #require(model.library.artists.first)
        #expect(artist.coverArt == nil)
        #expect(["cover-a1", "cover-a2"].contains(model.library.cover(of: artist)))

        server.update { $0.artistCover = "ar-1" }
        await model.sync(.automatic)
        // Also for a link that only knows the name, as in the menu of a song.
        #expect(model.library.cover(of: Artist(id: "ar1", name: "Artist")) == "ar-1")
        #expect(model.library.cover(of: Artist(id: "guest", name: "Guest", coverArt: "")) == nil)
    }

    @Test func everyoneOnASharedAlbumGetsItsCover() {
        let model = AppModel.preview(playing: false)
        var split = Album(id: "split", name: "Split", artist: "One", artistId: "one", coverArt: "cover-split", year: 2020)
        split.artists = [.init(id: "one"), .init(id: "two")]
        model.library.albums = [split, Album(id: "own", name: "Own", artist: "One", artistId: "one", coverArt: "cover-own", year: 2024)]
        #expect(model.library.cover(of: Artist(id: "one", name: "One")) == "cover-own")
        #expect(model.library.cover(of: Artist(id: "two", name: "Two")) == "cover-split")
    }

    @Test func rowsAppearOnlyWithAPlayHistory() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        #expect(!model.library.hasPlayHistory)
        #expect(model.historyRows.isEmpty)

        server.update { $0.played = ["a1": "2026-01-20T10:00:00Z"] }
        await model.sync(.automatic)
        #expect(model.library.hasPlayHistory)
        #expect(model.historyRows.map(\.row) == [.recentlyPlayed, .mostPlayed, .rediscover])
        let suggestions = Listing(model.listingInput(kind: .albums, filters: [])).suggestions
        #expect(suggestions.contains(.neverPlayed) && suggestions.contains(.notPlayedLately))

        // Whoever does not want to use it does not see any of it.
        model.preferences.scrobble = false
        #expect(model.library.hasPlayHistory)
        #expect(model.historyRows.isEmpty)
        let others = Listing(model.listingInput(kind: .albums, filters: [])).suggestions
        #expect(!others.contains(.neverPlayed) && !others.contains(.notPlayedLately))
    }

    @Test func findsOnTheDeviceFirstAndThenAsksTheServer() async throws {
        let finder = Finder()
        var input = Finder.Input(filters: [], facts: LibraryFacts(), artists: [], albums: [Album(id: "1", name: "Night Ferry")],
                                 playlists: [Playlist(id: "1", name: "Night drive")], songs: [])
        await finder.prepare(input)
        let answer = SearchResults(songs: [Song(id: "9", title: "Nightfall", playCount: 3), Song(id: "8", title: "Good night")])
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
        // Another text that is taken back before the server answers leaves nothing behind.
        let other = Task { await finder.find("nowhere") { _ in try? await Task.sleep(for: .seconds(60)); return nil } }
        while finder.text != "nowhere" { await Task.yield() }
        other.cancel()
        await other.value
        await finder.find("night") { _ in answer }
        #expect(!finder.isAsking)
        #expect(finder.hits.map(\.name) == ["Night drive", "Night Ferry", "Nightfall", "Good night"])
        // One letter more keeps what the server already said, even before it answers.
        await finder.find("nightf") { _ in
            #expect(finder.hits.map(\.name) == ["Nightfall"])
            return nil
        }
        #expect(finder.hits.map(\.name) == ["Nightfall"])

        // With a filter also the server's answers are narrowed, and nobody knows how often a playlist was played.
        input.filters = [.neverPlayed]
        await finder.prepare(input)
        await finder.find("night") { _ in answer }
        #expect(finder.hits.map(\.name) == ["Night Ferry", "Good night"])
        await finder.find("nothing") { _ in SearchResults() }
        #expect(finder.hits.isEmpty)
        #expect(!finder.isAsking)
    }
}

@Suite struct EndFinderTests {
    /// Where the button leads after the page has been at each of these places, on a page of 5000 points in a view of 800.
    private func end(after offsets: CGFloat..., page: CGFloat = 5000) -> EndFinder.End? {
        var finder = EndFinder()
        for offset in offsets { finder.move(to: offset, rest: page - 800 - offset, view: 800) }
        return finder.end
    }

    @Test func leadsWhereTheFingerIsHeading() {
        #expect(end(after: 600, 1200) == .bottom)
        #expect(end(after: 600, 1200, 1100) == .top)
        #expect(end(after: 600, 1200, 1100, 1300) == .bottom)
        // A list that grows without moving changes nothing.
        #expect(end(after: 1200, 1100, 1100) == .top)
    }

    @Test func turnsAroundAtTheEndAndLeavesAtTheTop() {
        #expect(end(after: 3000, 4200) == .top)
        #expect(end(after: 1200, 300) == nil)
        #expect(end(after: 0, 200) == nil)
    }

    @Test func aShortPageNeedsNoButton() {
        #expect(end(after: 0, 500, 900, page: 2300) == nil)
        #expect(end(after: 0, 500, 900, page: 2600) == .bottom)
    }
}

@Suite struct JumpScaleTests {
    @Test(arguments: [4, 12, 27, 180])
    func aMarkLeadsToItsOwnStop(count: Int) {
        let scale = JumpScale(height: 480, count: count, step: 24)
        #expect(scale.slots == min(count, 20))
        for slot in 0..<scale.slots {
            let middle = (CGFloat(slot) + 0.5) * scale.height / CGFloat(scale.slots)
            #expect(scale.stop(at: middle) == scale.stop(ofSlot: slot))
        }
        #expect(scale.stop(ofSlot: 0) == 0)
        #expect(scale.stop(ofSlot: scale.slots - 1) == count - 1)
    }

    @Test func aFingerReachesEveryStop() {
        let scale = JumpScale(height: 480, count: 100, step: 24)
        #expect(Set((-10...490).map { scale.stop(at: CGFloat($0)) }) == Set(0..<100))
        for stop in 0..<100 { #expect(scale.stop(at: scale.position(of: stop)) == stop) }
    }

    @Test func isCalmWithoutRoom() {
        #expect(JumpScale(height: 0, count: 5, step: 24).stop(at: 10) == 0)
        #expect(JumpScale(height: 100, count: 1, step: 24).stop(at: 10) == 0)
    }
}
