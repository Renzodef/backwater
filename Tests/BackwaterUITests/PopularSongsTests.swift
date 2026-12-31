import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

/// Counts what is asked and makes the second song the popular one.
private final class ListenTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var asked = 0
    var isDown = false
    var namesAreDown = false
    var isUnplayed = false
    var isUnknown = false
    var popular = "2"
    var calls: Int { lock.withLock { asked } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { asked += 1 }
        if isDown { throw URLError(.notConnectedToInternet) }
        // MusicBrainz knows nothing either.
        guard let question = request.httpBody else {
            return (Data("{\"recordings\":[]}".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let body = try JSONSerialization.jsonObject(with: question)
        let answer: [[String: Any]]
        if let names = body as? [[String: String]] {
            if namesAreDown { throw URLError(.timedOut) }
            answer = isUnknown ? [] : names.enumerated().map { ["index": $0.offset, "recording_mbid": String(format: "00000000-0000-4000-8000-%012d", Int($0.element["recording_name"]!.suffix(1))!)] }
        } else {
            answer = ((body as? [String: [String]])?["recording_mbids"] ?? []).map { ["recording_mbid": $0, "total_listen_count": isUnplayed ? 0 : $0.hasSuffix(popular) ? 5000 : 1000] }
        }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor
@Suite struct PopularSongsTests: AppModelTesting {
    private let songs = (1...6).map { Song(id: "s\($0)", title: "Song \($0)", musicBrainzId: String(format: "00000000-0000-4000-8000-%012d", $0)) }
    private let transport = ListenTransport()
    private func album(_ id: String) -> Album { Album(id: id, name: "Album \(id)", artist: "Artist") }

    private func model(paths: AppPaths = .temporary()) -> AppModel {
        AppModel(paths: paths, secrets: MemorySecretStore(), defaults: UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!,
                 backgroundDownloads: false, listenBrainz: ListenBrainz(userAgent: "test", transport: transport, pace: 0))
    }

    @Test func asksNobodyUntilItIsTurnedOn() async {
        let model = model()
        #expect(!model.preferences.popularSongs)
        #expect(await model.popularSongs(of: songs, on: album("a")) == nil)
        #expect(transport.calls == 0)
        model.preferences.popularSongs = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        #expect(transport.calls == 1)
        model.preferences.popularSongs = false
        #expect(await model.popularSongs(of: songs, on: album("a")) == nil)
    }

    @Test func remembersTheAnswerAlsoOffline() async {
        let paths = AppPaths.temporary()
        let first = model(paths: paths)
        first.preferences.popularSongs = true
        _ = await first.popularSongs(of: songs, on: album("a"))
        // The app was closed and opened again.
        let second = model(paths: paths)
        second.preferences.popularSongs = true
        #expect(await second.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        #expect(transport.calls == 1)
        second.preferences.offlineMode = true
        #expect(await second.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        #expect(await second.popularSongs(of: songs, on: album("b")) == .missing(.offline))
        #expect(transport.calls == 1)
    }

    @Test func saysWhenNobodyAnswers() async {
        let model = model()
        transport.isDown = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == nil)
        model.preferences.popularSongs = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .missing(.unanswered))
        // Without a connection that is no surprise.
        model.preferences.offlineMode = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .missing(.offline))
        model.preferences.offlineMode = false
        transport.isDown = false
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
    }

    @Test func doesNotTakeAnEarlierFailureForAnAnswer() async throws {
        let model = model()
        model.preferences.popularSongs = true
        let untagged = songs.map { Song(id: $0.id, title: $0.title, musicBrainzId: "") }
        let listens = untagged.map { "\"\($0.title)\":0" }.joined(separator: ",")
        let old = Data("{\"checked\":\(Date().timeIntervalSinceReferenceDate),\"listens\":{\(listens)},\"lookup\":2}".utf8)
        await model.library.cache.store(try JSONDecoder().decode(ListenCounts.self, from: old), for: "listens.a")
        transport.isDown = true
        #expect(await model.popularSongs(of: untagged, on: album("a")) == .missing(.unanswered))
        transport.isDown = false
        #expect(await model.popularSongs(of: untagged, on: album("a")) == .songs(["s2"]))
    }

    @Test func looksAgainAtEachVisitWhileThereAreNone() async {
        let model = model()
        model.preferences.popularSongs = true
        transport.isUnplayed = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .missing(.tooFewPlays))
        #expect(await model.popularSongs(of: songs, on: album("a")) == .missing(.tooFewPlays))
        #expect(transport.calls == 2)
        transport.isDown = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .missing(.unanswered))
        model.preferences.offlineMode = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .missing(.tooFewPlays))
        #expect(transport.calls == 3)
        model.preferences.offlineMode = false
        transport.isDown = false
        transport.isUnplayed = false
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        #expect(transport.calls == 4)
    }

    @Test func recalculatesWhenAsked() async {
        let model = model()
        model.preferences.popularSongs = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        transport.popular = "4"
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        // Without an answer the caller is told, and the stars from before stay.
        transport.isDown = true
        #expect(await model.popularSongs(of: songs, on: album("a"), recalculating: true) == .missing(.unanswered))
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        transport.isDown = false
        #expect(await model.popularSongs(of: songs, on: album("a"), recalculating: true) == .songs(["s4"]))
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s4"]))
        #expect(transport.calls == 3)
    }

    @Test func asksAgainWhenTheTagsChangeOrAMonthHasPassed() async {
        let model = model()
        model.preferences.popularSongs = true
        let old = ListenCounts(checked: Date(timeIntervalSinceNow: -31 * 86_400), listens: Dictionary(uniqueKeysWithValues: songs.compactMap(\.musicBrainzId).map { ($0, $0.hasSuffix("3") ? 900 : 200) }))
        await model.library.cache.store(old, for: "listens.a")
        transport.isDown = true
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s3"]))
        transport.isDown = false
        #expect(await model.popularSongs(of: songs, on: album("a")) == .songs(["s2"]))
        #expect(transport.calls == 2)
        var changed = songs
        changed[0].musicBrainzId = "00000000-0000-4000-8000-000000000012"
        #expect(await model.popularSongs(of: changed, on: album("a")) == .songs(["s1", "s2"]))
        #expect(transport.calls == 3)
    }

    @Test func findsAlbumsWithoutTagsByName() async {
        let model = model()
        model.preferences.popularSongs = true
        let untagged = songs.map { Song(id: $0.id, title: $0.title, musicBrainzId: "") }
        #expect(await model.popularSongs(of: untagged, on: album("a")) == .songs(["s2"]))
        #expect(transport.calls == 2)
        #expect(await model.popularSongs(of: untagged, on: album("a")) == .songs(["s2"]))
        #expect(transport.calls == 2)
        // Nothing to look for without an artist, but a short record will do.
        #expect(await model.popularSongs(of: untagged, on: Album(id: "b", name: "Album b")) == .missing(.unrecognized))
        #expect(transport.calls == 2)
        #expect(await model.popularSongs(of: Array(untagged.prefix(3)), on: album("c")) == .songs(["s2"]))
        #expect(transport.calls == 4)
    }

    @Test func saysWhenTheSongsAreNotRecognized() async {
        let model = model()
        model.preferences.popularSongs = true
        let untagged = songs.map { Song(id: $0.id, title: $0.title, musicBrainzId: "") }
        transport.isUnknown = true
        #expect(await model.popularSongs(of: untagged, on: album("a")) == .missing(.unrecognized))
        #expect(await model.library.keepListens(of: untagged, on: album("a")))
        #expect(await model.library.hasKeptListens(albumID: "a"))
        transport.isUnknown = false
        #expect(await model.popularSongs(of: untagged, on: album("a")) == .songs(["s2"]))
    }

    private func taggedServer() async throws -> FakeServer {
        let server = try await FakeServer()
        server.update { $0.songsPerAlbum = 5; $0.isTagged = true; $0.songSeconds = 0.1 }
        return server
    }

    private func signedIn(_ server: FakeServer) async throws -> AppModel {
        try await signedIn(server, listenBrainz: ListenBrainz(userAgent: "test", transport: transport, pace: 0))
    }

    /// What an album shows on a plane, after the system or the user has emptied the caches.
    private func starsWithoutConnection(_ model: AppModel, album id: String) async -> AlbumStars? {
        await model.clearLibraryData()
        model.preferences.offlineMode = true
        defer { model.preferences.offlineMode = false }
        return await model.popularSongs(of: model.downloads.index.songs(inAlbum: id), on: album(id))
    }

    private func waitForDownload(_ model: AppModel, songs: Int) async {
        #expect(await eventually { model.downloads.index.count == songs })
    }

    @Test func comeWithADownloadedAlbum() async throws {
        let server = try await taggedServer()
        defer { withExtendedLifetime(server) {} }
        let model = try await signedIn(server)
        model.preferences.popularSongs = true
        await model.download(album: Album(id: "a1", name: "Album a1"))
        await waitForDownload(model, songs: 5)
        #expect(transport.calls == 1)
        #expect(await starsWithoutConnection(model, album: "a1") == .songs(["a12"]))
        #expect(transport.calls == 1)
        await model.removeAllDownloads()
        #expect(await !model.library.hasKeptListens(albumID: "a1"))
    }

    @Test func comeForEarlierDownloadsWhenTurnedOn() async throws {
        let server = try await taggedServer()
        let model = try await signedIn(server)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        await model.download(album: Album(id: "a2", name: "Album a2"))
        await waitForDownload(model, songs: 10)
        await model.keepPopularSongs()
        #expect(transport.calls == 0)
        model.preferences.popularSongs = true
        await model.keepPopularSongs()
        #expect(transport.calls == 2)
        let asked = server.count("getAlbum")
        await model.keepPopularSongs()
        #expect(transport.calls == 2)
        #expect(server.count("getAlbum") == asked)
        #expect(await starsWithoutConnection(model, album: "a2") == .songs(["a22"]))
    }

    @Test func comeWithTheNextSyncWhenNobodyAnswered() async throws {
        let server = try await taggedServer()
        defer { withExtendedLifetime(server) {} }
        let model = try await signedIn(server)
        model.preferences.popularSongs = true
        transport.isDown = true
        await model.download(album: Album(id: "a1", name: "Album a1"))
        await waitForDownload(model, songs: 5)
        #expect(await !model.library.hasKeptListens(albumID: "a1"))
        transport.isDown = false
        let before = transport.calls
        await model.sync(.automatic)
        #expect(await eventually { transport.calls == before + 1 && !model.isKeepingPopularSongs })
        #expect(await starsWithoutConnection(model, album: "a1") == .songs(["a12"]))
    }

    @Test func comeWithADownloadedAlbumWithoutTags() async throws {
        let server = try await taggedServer()
        server.update { $0.isTagged = false }
        let model = try await signedIn(server)
        model.preferences.popularSongs = true
        await model.download(album: Album(id: "a1", name: "Album a1"))
        await waitForDownload(model, songs: 5)
        #expect(transport.calls == 2)
        #expect(await starsWithoutConnection(model, album: "a1") == .songs(["a12"]))
        #expect(transport.calls == 2)
    }

    @Test func comeForTaggedAlbumsWhileNamesAreNotAnswered() async throws {
        let server = try await taggedServer()
        server.update { $0.untagged = ["a1"] }
        let model = try await signedIn(server)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        await model.download(album: Album(id: "a2", name: "Album a2"))
        await waitForDownload(model, songs: 10)
        transport.namesAreDown = true
        model.preferences.popularSongs = true
        await model.keepPopularSongs()
        #expect(await !model.library.hasKeptListens(albumID: "a1"))
        #expect(await model.library.hasKeptListens(albumID: "a2"))
        transport.namesAreDown = false
        await model.keepPopularSongs()
        #expect(await model.library.hasKeptListens(albumID: "a1"))
    }

    @Test func comeWithADownloadedSingle() async throws {
        let server = try await FakeServer()
        server.update { $0.songsPerAlbum = 1 }
        let model = try await signedIn(server)
        model.preferences.popularSongs = true
        transport.popular = "1"
        await model.download(album: Album(id: "a1", name: "Album a1"))
        await waitForDownload(model, songs: 1)
        #expect(await starsWithoutConnection(model, album: "a1") == .songs(["a11"]))
    }

    @Test func looksOnceAtADownloadThatCannotBeCompared() async {
        let library = model().library
        let untagged = songs.map { Song(id: $0.id, title: $0.title, musicBrainzId: "") }
        #expect(await library.keepListens(of: untagged, on: Album(id: "a", name: "Album a")))
        #expect(await library.hasKeptListens(albumID: "a"))
        #expect(transport.calls == 0)
    }

    // MARK: Downloading only some songs of an album

    private func onDevice(_ model: AppModel) -> Set<String> { Set(model.downloads.index.songs.keys) }

    @Test func downloadsOnlyTheSongsWithAStar() async throws {
        let server = try await taggedServer()
        server.update { $0.starredSongs = ["a13"] }
        let model = try await signedIn(server)
        let album = Album(id: "a1", name: "Album a1")
        #expect(model.downloadChoices(of: album) == [.everything, .favorites])
        model.preferences.popularSongs = true
        #expect(model.downloadChoices(of: album) == [.everything, .stars, .favorites])
        #expect(model.downloadChoices(of: album, stars: []) == [.everything, .favorites])

        await model.download(.stars, of: album)
        await waitForDownload(model, songs: 1)
        #expect(model.downloadCount(of: album) == DownloadCount(["a12"], staying: [], part: .stars))
        #expect(model.downloadChoices(of: album) == [.everything, .favorites])
        #expect(model.downloadChoices(of: album, stars: ["a12"]) == [.everything, .favorites])
        #expect(model.downloadChoices(of: album, stars: ["a14"]) == [.everything, .stars, .favorites])
        #expect(await model.library.hasKeptListens(albumID: "a1"))

        // A favorite that comes by itself stands beside it.
        await model.download(playlist: model.library.favorites)
        await waitForDownload(model, songs: 2)
        #expect(model.downloadCount(of: album) == DownloadCount(["a12", "a13"], staying: ["a13"], part: .starsAndFavorites))
        #expect(model.downloadChoices(of: album) == [.everything])

        await model.download(.everything, of: album)
        await waitForDownload(model, songs: 5)
        #expect(model.downloadCount(of: album).part == .everything)
        #expect(model.downloadChoices(of: album).isEmpty)
        #expect(model.downloads.index.starSongs.isEmpty)
    }

    @Test func aSongWithAStarStaysWithoutItsHeart() async throws {
        let server = try await taggedServer()
        server.update { $0.starredSongs = ["a12", "a13"] }
        let model = try await signedIn(server)
        model.preferences.popularSongs = true
        let album = Album(id: "a1", name: "Album a1")
        await model.download(playlist: model.library.favorites)
        await waitForDownload(model, songs: 2)
        #expect(model.downloadCount(of: album) == DownloadCount(["a12", "a13"], staying: ["a12", "a13"], part: .favorites))
        // It is here already, but now the user wants it for its star.
        await model.download(.stars, of: album)
        #expect(model.downloadCount(of: album).part == .starsAndFavorites)
        model.library.unstar(model.library.starred.songs)
        #expect(await eventually { server.count("unstar") > 0 })
        await model.sync(.automatic)
        #expect(await eventually { onDevice(model) == ["a12"] })
        #expect(model.downloadCount(of: album) == DownloadCount(["a12"], staying: [], part: .stars))
        model.removeDownloads(of: album)
        #expect(onDevice(model).isEmpty && model.downloads.index.starSongs.isEmpty)
    }

    @Test func downloadsOnlyTheFavoritesOfAnAlbum() async throws {
        let server = try await taggedServer()
        server.update { $0.starredSongs = ["a11", "a13", "a21"] }
        let model = try await signedIn(server)
        let album = Album(id: "a1", name: "Album a1")
        await model.download(.favorites, of: album)
        await waitForDownload(model, songs: 2)
        #expect(onDevice(model) == ["a11", "a13"])
        #expect(model.downloadCount(of: album).part == .favorites)
        #expect(model.downloadChoices(of: album) == [.everything])
        #expect(!model.preferences.downloadFavorites)
    }

    @Test func tellsStarsAndFavoritesApartFromOtherSongs() async throws {
        let server = try await taggedServer()
        server.update { $0.starredSongs = ["a13"] }
        let model = try await signedIn(server)
        model.preferences.popularSongs = true
        let album = Album(id: "a1", name: "Album a1")
        await model.download(.stars, of: album)
        await waitForDownload(model, songs: 1)
        await model.download(.favorites, of: album)
        await waitForDownload(model, songs: 2)
        #expect(model.downloadCount(of: album) == DownloadCount(["a12", "a13"], staying: [], part: .starsAndFavorites))
        #expect(model.downloadChoices(of: album) == [.everything])
    }

    @Test func saysWhyThereIsNoStarToDownload() async throws {
        let server = try await taggedServer()
        defer { withExtendedLifetime(server) {} }
        let model = try await signedIn(server)
        model.preferences.popularSongs = true
        transport.isUnplayed = true
        await model.download(.stars, of: Album(id: "a1", name: "Album a1"))
        #expect(model.library.notice == String(localized: AlbumStars.Obstacle.tooFewPlays.message))
        #expect(model.downloads.arriving.isEmpty && model.downloads.index.starSongs.isEmpty)
    }
}
