import BackwaterKit
import Foundation
import Testing

private func recording(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }

private func album(_ count: Int, identified: Int? = nil) -> [Song] {
    (1...count).map { Song(id: "s\($0)", title: "Song \($0)", musicBrainzId: $0 <= identified ?? count ? recording($0) : "") }
}

private func counts(_ values: [Int]) -> [String: Int] {
    Dictionary(uniqueKeysWithValues: values.enumerated().map { (recording($0.offset + 1), $0.element) })
}

/// Answers like ListenBrainz and remembers what it was asked.
private final class ListenTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [(request: URLRequest, recordings: [String], date: Date)] = []
    var status = 200
    var headers: [String: String] = [:]

    var asked: [(request: URLRequest, recordings: [String], date: Date)] { lock.withLock { log } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: [String]]
        let recordings = body?["recording_mbids"] ?? []
        lock.withLock { log.append((request, recordings, Date())) }
        let answer = recordings.map { id -> [String: Any] in
            let number = Int(id.suffix(12)) ?? 0
            return ["recording_mbid": id, "total_listen_count": number == 1 ? NSNull() : number * 10 as Any, "total_user_count": 1]
        }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}

struct PopularSongsTests {
    @Test func marksWhatStandsOut() {
        let listens = counts([240_000, 2_200_000, 750_000, 1_450_000, 600_000, 420_000, 350_000, 130_000])
        #expect(PopularSongs.pick(from: album(8), listens: listens) == ["s2", "s4"])
    }

    @Test func marksThreeAtMost() {
        let listens = counts([900, 800, 700, 600, 100, 100, 100, 100, 100])
        #expect(PopularSongs.pick(from: album(9), listens: listens) == ["s1", "s2", "s3"])
    }

    @Test func marksTheFirstWhenNothingStandsOut() {
        #expect(PopularSongs.pick(from: album(5), listens: counts([1000, 1050, 1300, 1100, 990])) == ["s3"])
        #expect(PopularSongs.pick(from: album(5), listens: counts([90, 3, 2, 1, 0])) == ["s1"])
        #expect(PopularSongs.pick(from: album(5), listens: counts([10, 3, 2, 1, 0])) == ["s1"])
    }

    @Test func marksWhatIsCloseToTheFirst() {
        #expect(PopularSongs.pick(from: album(5), listens: counts([1000, 1080, 1200, 1050, 990])) == ["s2", "s3"])
        #expect(PopularSongs.pick(from: album(5), listens: counts([1000, 1001, 1002, 1003, 1004])) == ["s3", "s4", "s5"])
    }

    @Test func leavesTheFirstAloneWhenSomethingStandsOut() {
        #expect(PopularSongs.pick(from: album(5), listens: counts([150, 145, 100, 90, 80])) == ["s1"])
    }

    @Test func marksNothingWhenAlmostNobodyListens() {
        #expect(PopularSongs.pick(from: album(5), listens: counts([9, 3, 2, 1, 0])).isEmpty)
        #expect(PopularSongs.pick(from: album(5), listens: counts([0, 0, 0, 0, 0])).isEmpty)
        #expect(PopularSongs.pick(from: album(5), listens: [:]).isEmpty)
    }

    @Test func asksOnlyWhenEnoughSongsAreIdentified() {
        #expect(PopularSongs.recordings(of: album(10, identified: 8)).count == 8)
        #expect(PopularSongs.recordings(of: album(10, identified: 7)).isEmpty)
        #expect(PopularSongs.recordings(of: album(3)).isEmpty)
        #expect(PopularSongs.recordings(of: []).isEmpty)
    }

    @Test func acceptsOnlyASingleIdentifier() {
        let id = recording(1)
        #expect(PopularSongs.recording(of: Song(id: "1", title: "", musicBrainzId: "ABCDEF00-0000-4000-8000-000000000001")) == "abcdef00-0000-4000-8000-000000000001")
        #expect(PopularSongs.recording(of: Song(id: "1", title: "", musicBrainzId: "\(id)/\(id)")) == nil)
        #expect(PopularSongs.recording(of: Song(id: "1", title: "", musicBrainzId: "")) == nil)
        #expect(PopularSongs.recording(of: Song(id: "1", title: "")) == nil)
    }

    @Test func readsTheIdentifierNavidromeSends() throws {
        let json = #"{"id":"1","title":"Low Tide","musicBrainzId":"00000000-0000-4000-8000-000000000001"}"#
        #expect(try JSONDecoder().decode(Song.self, from: Data(json.utf8)).musicBrainzId == recording(1))
        #expect(try JSONDecoder().decode(Song.self, from: Data(#"{"id":"1","title":"Low Tide"}"#.utf8)).musicBrainzId == nil)
    }
}

struct ListenBrainzTests {
    @Test func sendsTheRecordingsAndNothingElse() async throws {
        let transport = ListenTransport()
        let service = ListenBrainz(userAgent: "Backwater/1 ( https://example.org )", transport: transport, pace: 0)
        #expect(await service.listens(of: [recording(1), recording(2)]) == [recording(1): 0, recording(2): 20])
        let request = try #require(transport.asked.first?.request)
        #expect(request.url?.absoluteString == "https://api.listenbrainz.org/1/popularity/recording")
        #expect(request.httpMethod == "POST")
        #expect(request.allHTTPHeaderFields == ["User-Agent": "Backwater/1 ( https://example.org )", "Content-Type": "application/json"])
        #expect(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: [String]] == ["recording_mbids": [recording(1), recording(2)]])
    }

    @Test func dividesLongAlbumsAndKeepsItsPace() async {
        let transport = ListenTransport()
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0.3)
        #expect(await service.listens(of: (1...450).map(recording))?.count == 450)
        #expect(transport.asked.map(\.recordings.count) == [200, 200, 50])
        let dates = transport.asked.map(\.date)
        #expect(zip(dates, dates.dropFirst()).allSatisfy { $1.timeIntervalSince($0) >= 0.28 })
    }

    @Test(arguments: [401, 403, 429, 500]) func staysQuietAfterARefusal(status: Int) async {
        let transport = ListenTransport()
        transport.status = status
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        #expect(await service.listens(of: [recording(2)]) == nil)
        transport.status = 200
        #expect(await service.listens(of: [recording(2)]) == nil)
        #expect(transport.asked.count == 1)
    }

    @Test func waitsAsLongAsItIsTold() async throws {
        let transport = ListenTransport()
        (transport.status, transport.headers) = (429, ["X-RateLimit-Reset-In": "1"])
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        #expect(await service.listens(of: [recording(2)]) == nil)
        transport.status = 200
        try await Task.sleep(for: .seconds(1.1))
        #expect(await service.listens(of: [recording(2)]) == [recording(2): 20])
    }

    @Test func doesNotAskForAnAlbumThatWasLeft() async {
        let transport = ListenTransport()
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0.5)
        _ = await service.listens(of: [recording(2)])
        let left = Task { await service.listens(of: [recording(3)]) }
        try? await Task.sleep(for: .milliseconds(50))
        left.cancel()
        #expect(await left.value == nil)
        #expect(transport.asked.count == 1)
    }
}
