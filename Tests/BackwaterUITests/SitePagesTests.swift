import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

/// Knows one artist, one article and nothing else.
private final class SiteTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [String] = []
    var isDown = false
    var isSlow = false
    private(set) var isAnswering = false
    var leadsTo = "https://it.wikipedia.org/wiki/Ines_Morrow"
    var calls: [String] { lock.withLock { asked } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { asked.append(request.url!.host()!) }
        if isSlow {
            isAnswering = true
            try await Task.sleep(for: .seconds(LibraryStore.longestSearch + 1))
            isAnswering = false
        }
        if isDown { throw URLError(.notConnectedToInternet) }
        let isCheck = request.httpMethod == "HEAD"
        let url = isCheck ? URL(string: leadsTo)! : request.url!
        let links = ["https://rateyourmusic.com/artist/ines_morrow", "https://www.wikidata.org/wiki/Q1"].map { "{\"url\":{\"resource\":\"\($0)\"}}" }.joined(separator: ",")
        let answer = isCheck ? "" : "{\"id\":\"\(SitePagesTests.artistID)\",\"relations\":[\(links)]}"
        return (Data(answer.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor
@Suite struct SitePagesTests {
    nonisolated static let artistID = "00000000-0000-4000-8000-000000000001"
    private let artist = MusicSite.Subject.artist("Ines Morrow", id: artistID)
    private let transport = SiteTransport()

    private func model(paths: AppPaths = .temporary()) -> AppModel {
        AppModel(paths: paths, secrets: MemorySecretStore(), defaults: UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!,
                 backgroundDownloads: false, listenBrainz: ListenBrainz(userAgent: "test", transport: transport, pace: 0))
    }

    @Test func opensThePageAndRemembersIt() async {
        let paths = AppPaths.temporary()
        let first = model(paths: paths)
        #expect(await first.library.address(of: artist, on: .rateYourMusic)?.absoluteString == "https://rateyourmusic.com/artist/ines_morrow")
        // The app was closed and opened again.
        let second = model(paths: paths)
        #expect(await second.library.address(of: artist, on: .rateYourMusic)?.absoluteString == "https://rateyourmusic.com/artist/ines_morrow")
        #expect(await second.library.address(of: artist, on: .musicBrainz)?.absoluteString == "https://musicbrainz.org/artist/\(Self.artistID)")
        #expect(transport.calls == ["musicbrainz.org"])
    }

    @Test func searchesWhenThereIsNoPage() async {
        let model = model()
        #expect(await model.library.address(of: artist, on: .discogs) == MusicSite.discogs.address(of: artist))
        transport.isDown = true
        let unknown = MusicSite.Subject.artist("Somebody Else", id: "00000000-0000-4000-8000-000000000002")
        #expect(await model.library.address(of: unknown, on: .rateYourMusic) == MusicSite.rateYourMusic.address(of: unknown))
        // Nobody answered, so the next tap asks again.
        transport.isDown = false
        #expect(await model.library.address(of: unknown, on: .rateYourMusic)?.path() == "/artist/ines_morrow")
    }

    @Test func opensAnArticleOnlyWhenThereIsOne() async {
        let model = model()
        #expect(await model.library.address(of: artist, on: .wikipedia)?.absoluteString == "https://it.wikipedia.org/wiki/Ines_Morrow")
        transport.leadsTo = "https://www.wikidata.org/wiki/Special:GoToLinkedPage/itwiki,enwiki/Q1"
        #expect(await model.library.address(of: artist, on: .wikipedia) == MusicSite.wikipedia.address(of: artist))
    }

    @Test func asksNobodyOffline() async {
        let model = model()
        model.preferences.offlineMode = true
        #expect(await model.library.address(of: artist, on: .rateYourMusic) == MusicSite.rateYourMusic.address(of: artist))
        #expect(transport.calls.isEmpty)
    }

    @Test func doesNotKeepAnyoneWaiting() async {
        let model = model()
        transport.isSlow = true
        let start = ContinuousClock.now
        #expect(await model.library.address(of: artist, on: .rateYourMusic) == MusicSite.rateYourMusic.address(of: artist))
        #expect(ContinuousClock.now - start < .seconds(LibraryStore.longestSearch + 2))
        // The answer still comes, and the next tap has it at once.
        while transport.isAnswering { try? await Task.sleep(for: .milliseconds(50)) }
        transport.isSlow = false
        #expect(await model.library.address(of: artist, on: .rateYourMusic)?.path() == "/artist/ines_morrow")
        #expect(transport.calls == ["musicbrainz.org"])
    }

    @Test func asksOnceForTwoTaps() async {
        let model = model()
        async let one = model.library.address(of: artist, on: .rateYourMusic)
        async let two = model.library.address(of: artist, on: .listenBrainz)
        #expect(await one?.host() == "rateyourmusic.com")
        #expect(await two?.absoluteString == "https://listenbrainz.org/artist/\(Self.artistID)/")
        #expect(transport.calls == ["musicbrainz.org"])
    }
}
