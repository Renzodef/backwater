import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

/// Knows one artist and nothing else.
private final class PageTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var asked = 0
    var isDown = false
    /// Lets everyone wait until it is set back.
    var isSlow = false
    var links = ["https://rateyourmusic.com/artist/ines_morrow"]
    var calls: Int { lock.withLock { asked } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { asked += 1 }
        while isSlow { try await Task.sleep(for: .milliseconds(50)) }
        if isDown { throw URLError(.notConnectedToInternet) }
        let relations = links.map { "{\"url\":{\"resource\":\"\($0)\"}}" }.joined(separator: ",")
        return (Data("{\"id\":\"\(RateYourMusicPageTests.artistID)\",\"relations\":[\(relations)]}".utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor
@Suite struct RateYourMusicPageTests {
    nonisolated static let artistID = "00000000-0000-4000-8000-000000000001"
    private let artist = RateYourMusic.Subject.artist("Ines Morrow", id: artistID)
    private let page = URL(string: "https://rateyourmusic.com/artist/ines_morrow")
    private let transport = PageTransport()

    private func model(paths: AppPaths = .temporary()) -> AppModel {
        AppModel(paths: paths, secrets: MemorySecretStore(), defaults: UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!,
                 backgroundDownloads: false, listenBrainz: ListenBrainz(userAgent: "test", transport: transport, pace: 0))
    }

    @Test func opensThePageAndRemembersIt() async {
        let paths = AppPaths.temporary()
        let first = model(paths: paths)
        #expect(await first.library.rateYourMusicPage(of: artist) == page)
        // The app was closed and opened again.
        let second = model(paths: paths)
        #expect(await second.library.rateYourMusicPage(of: artist) == page)
        #expect(transport.calls == 1)
    }

    @Test func searchesWhenThereIsNoPage() async {
        let model = model()
        transport.links = ["https://www.discogs.com/artist/1"]
        #expect(await model.library.rateYourMusicPage(of: artist) == RateYourMusic.search(for: artist))
        #expect(await model.library.rateYourMusicPage(of: artist) == RateYourMusic.search(for: artist))
        #expect(transport.calls == 1)
    }

    @Test func asksAgainWhenNobodyAnswered() async {
        let model = model()
        transport.isDown = true
        #expect(await model.library.rateYourMusicPage(of: artist) == RateYourMusic.search(for: artist))
        transport.isDown = false
        #expect(await model.library.rateYourMusicPage(of: artist) == page)
    }

    @Test func asksNobodyOffline() async {
        let model = model()
        model.preferences.offlineMode = true
        #expect(await model.library.rateYourMusicPage(of: artist) == RateYourMusic.search(for: artist))
        #expect(transport.calls == 0)
    }

    @Test func doesNotKeepAnyoneWaiting() async {
        let model = model()
        transport.isSlow = true
        #expect(await model.library.rateYourMusicPage(of: artist) == RateYourMusic.search(for: artist))
        // The answer still comes, and the next tap has it.
        transport.isSlow = false
        #expect(await model.library.rateYourMusicPage(of: artist) == page)
        #expect(transport.calls == 1)
    }

    @Test func asksOnceForTwoTaps() async {
        let model = model()
        async let one = model.library.rateYourMusicPage(of: artist)
        async let two = model.library.rateYourMusicPage(of: artist)
        #expect(await [one, two] == [page, page])
        #expect(transport.calls == 1)
    }
}
