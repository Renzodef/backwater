import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

/// Counts what is asked and makes the second song the popular one.
private final class ListenTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var asked = 0
    var isDown = false
    var calls: Int { lock.withLock { asked } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { asked += 1 }
        if isDown { throw URLError(.notConnectedToInternet) }
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: [String]]
        let answer = (body?["recording_mbids"] ?? []).map { ["recording_mbid": $0, "total_listen_count": $0.hasSuffix("2") ? 5000 : 1000] as [String: Any] }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor
@Suite struct PopularSongsTests {
    private let songs = (1...6).map { Song(id: "s\($0)", title: "Song \($0)", musicBrainzId: String(format: "00000000-0000-4000-8000-%012d", $0)) }
    private let transport = ListenTransport()

    private func model(paths: AppPaths = .temporary()) -> AppModel {
        AppModel(paths: paths, secrets: MemorySecretStore(), defaults: UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!,
                 backgroundDownloads: false, listenBrainz: ListenBrainz(userAgent: "test", transport: transport, pace: 0))
    }

    @Test func asksNobodyUntilItIsTurnedOn() async {
        let model = model()
        #expect(!model.preferences.popularSongs)
        #expect(await model.popularSongs(of: songs, albumID: "a").isEmpty)
        #expect(transport.calls == 0)
        model.preferences.popularSongs = true
        #expect(await model.popularSongs(of: songs, albumID: "a") == ["s2"])
        #expect(transport.calls == 1)
        model.preferences.popularSongs = false
        #expect(await model.popularSongs(of: songs, albumID: "a").isEmpty)
    }

    @Test func remembersTheAnswerAlsoOffline() async {
        let paths = AppPaths.temporary()
        let first = model(paths: paths)
        first.preferences.popularSongs = true
        _ = await first.popularSongs(of: songs, albumID: "a")
        // The app was closed and opened again.
        let second = model(paths: paths)
        second.preferences.popularSongs = true
        #expect(await second.popularSongs(of: songs, albumID: "a") == ["s2"])
        #expect(transport.calls == 1)
        second.preferences.offlineMode = true
        #expect(await second.popularSongs(of: songs, albumID: "a") == ["s2"])
        #expect(await second.popularSongs(of: songs, albumID: "b").isEmpty)
        #expect(transport.calls == 1)
    }

    @Test func asksAgainWhenTheTagsChangeOrAMonthHasPassed() async {
        let model = model()
        model.preferences.popularSongs = true
        let recordings = PopularSongs.recordings(of: songs)
        let old = ListenCounts(checked: Date(timeIntervalSinceNow: -31 * 86_400), listens: Dictionary(uniqueKeysWithValues: recordings.map { ($0, $0.hasSuffix("3") ? 900 : 200) }))
        await model.library.cache.store(old, for: "listens.a")
        transport.isDown = true
        #expect(await model.popularSongs(of: songs, albumID: "a") == ["s3"])
        transport.isDown = false
        #expect(await model.popularSongs(of: songs, albumID: "a") == ["s2"])
        #expect(transport.calls == 2)
        var changed = songs
        changed[0].musicBrainzId = "00000000-0000-4000-8000-000000000012"
        #expect(await model.popularSongs(of: changed, albumID: "a") == ["s1", "s2"])
        #expect(transport.calls == 3)
    }

    @Test func leavesAlbumsWithoutTagsAlone() async {
        let model = model()
        model.preferences.popularSongs = true
        #expect(await model.popularSongs(of: songs.map { Song(id: $0.id, title: $0.title, musicBrainzId: "") }, albumID: "a").isEmpty)
        #expect(transport.calls == 0)
    }
}
