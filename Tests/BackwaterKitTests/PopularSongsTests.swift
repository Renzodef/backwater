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

private func pick(_ count: Int, _ values: [Int]) -> Set<String> {
    PopularSongs.pick(from: album(count), by: .recordings([]), listens: counts(values))
}

/// Answers like ListenBrainz and remembers what it was asked.
private final class ListenTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [(request: URLRequest, recordings: [String], date: Date)] = []
    private var names: [[[String: String]]] = []
    var status = 200
    /// The status of the address that looks up names, when it differs.
    var namesStatus: Int?
    var headers: [String: String] = [:]
    /// Names that ListenBrainz does not know.
    var unknown: Set<String> = []

    var askedNames: [[[String: String]]] { lock.withLock { names } }

    var asked: [(request: URLRequest, recordings: [String], date: Date)] { lock.withLock { log } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if request.url?.host() == "labs.api.listenbrainz.org" { return try lookup(request) }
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

    /// "Song 7" is recording 7. The answers come in no useful order, like the real ones.
    private func lookup(_ request: URLRequest) throws -> (Data, URLResponse) {
        let rows = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [[String: String]] ?? []
        lock.withLock { names.append(rows) }
        let answer = rows.enumerated().reversed().compactMap { index, row -> [String: Any]? in
            guard let title = row["recording_name"], !unknown.contains(title), let number = title.split(separator: " ").last.flatMap({ Int($0) }) else { return nil }
            return ["index": index, "recording_arg": title, "recording_mbid": recording(number).uppercased(), "release_name": "Album"]
        }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: request.url!, statusCode: namesStatus ?? status, httpVersion: nil, headerFields: headers)!)
    }
}

struct PopularSongsTests {
    @Test func marksWhatStandsOut() {
        #expect(pick(8, [240_000, 2_200_000, 750_000, 1_450_000, 600_000, 420_000, 350_000, 130_000]) == ["s2", "s4"])
    }

    @Test func marksThreeAtMost() {
        #expect(pick(9, [900, 800, 700, 600, 100, 100, 100, 100, 100]) == ["s1", "s2", "s3"])
    }

    @Test func marksTheFirstWhenNothingStandsOut() {
        #expect(pick(5, [1000, 1050, 1300, 1100, 990]) == ["s3"])
        #expect(pick(5, [90, 3, 2, 1, 0]) == ["s1"])
        #expect(pick(5, [10, 3, 2, 1, 0]) == ["s1"])
    }

    @Test func marksWhatIsCloseToTheFirst() {
        #expect(pick(5, [1000, 1080, 1200, 1050, 990]) == ["s2", "s3"])
        #expect(pick(5, [1000, 1001, 1002, 1003, 1004]) == ["s3", "s4", "s5"])
    }

    @Test func leavesTheFirstAloneWhenSomethingStandsOut() {
        #expect(pick(5, [150, 145, 100, 90, 80]) == ["s1"])
    }

    @Test func marksNothingWhenAlmostNobodyListens() {
        #expect(pick(5, [9, 3, 2, 1, 0]).isEmpty)
        #expect(pick(5, [0, 0, 0, 0, 0]).isEmpty)
        #expect(pick(5, []).isEmpty)
    }

    @Test func comparesByTagsAndOtherwiseByName() {
        let named = Album(id: "a", name: "Album", artist: "Artist")
        #expect(PopularSongs.comparison(of: album(10, identified: 8), on: named) == .recordings((1...8).map(recording)))
        let titles = (1...10).map { "Song \($0)" }.sorted()
        #expect(PopularSongs.comparison(of: album(10, identified: 7), on: named) == .names(titles, artist: "Artist", album: "Album"))
        #expect(PopularSongs.comparison(of: album(10, identified: 7), on: Album(id: "a", name: "Album")) == nil)
        #expect(PopularSongs.comparison(of: album(10, identified: 7), on: Album(id: "a", name: "", artist: "Artist")) == nil)
        #expect(PopularSongs.comparison(of: album(3), on: named) == nil)
        #expect(PopularSongs.comparison(of: [], on: named) == nil)
    }

    @Test func marksOneOfTwoSongsWithTheSameName() {
        let titles = ["Interlude", "Low Tide", "Interlude", "Salt", "Rope", "Lamp"]
        let songs = titles.enumerated().map { Song(id: "s\($0.offset + 1)", title: $0.element) }
        let listens = ["Interlude": 5000, "Low Tide": 100, "Salt": 90, "Rope": 80, "Lamp": 70]
        #expect(PopularSongs.pick(from: songs, by: .names([], artist: "", album: ""), listens: listens) == ["s1"])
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
        #expect(await service.listens(for: .recordings([recording(1), recording(2)])) == [recording(1): 0, recording(2): 20])
        let request = try #require(transport.asked.first?.request)
        #expect(request.url?.absoluteString == "https://api.listenbrainz.org/1/popularity/recording")
        #expect(request.httpMethod == "POST")
        #expect(request.allHTTPHeaderFields == ["User-Agent": "Backwater/1 ( https://example.org )", "Content-Type": "application/json"])
        #expect(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: [String]] == ["recording_mbids": [recording(1), recording(2)]])
    }

    @Test func findsSongsWithoutTagsByName() async throws {
        let transport = ListenTransport()
        let service = ListenBrainz(userAgent: "Backwater/1", transport: transport, pace: 0)
        let titles = ["Song 2", "Song 3", "Song 4", "Song 5", "Lost"]
        #expect(await service.listens(for: .names(titles, artist: "Artist", album: "Album"))
            == ["Song 2": 20, "Song 3": 30, "Song 4": 40, "Song 5": 50, "Lost": 0])
        #expect(transport.askedNames == [titles.map { ["artist_credit_name": "Artist", "recording_name": $0, "release_name": "Album"] }])
        #expect(transport.asked.map(\.recordings) == [(2...5).map(recording)])
    }

    @Test func comparesNothingWhenTooManyNamesAreUnknown() async {
        let transport = ListenTransport()
        transport.unknown = ["Song 2", "Song 3"]
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let titles = (2...6).map { "Song \($0)" }
        #expect(await service.listens(for: .names(titles, artist: "Artist", album: "Album")) == Dictionary(uniqueKeysWithValues: titles.map { ($0, 0) }))
        #expect(transport.asked.isEmpty)
    }

    @Test func keepsAskingForTagsWhenNamesAreRefused() async {
        let transport = ListenTransport()
        transport.namesStatus = 503
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let names = PopularSongs.Comparison.names((2...6).map { "Song \($0)" }, artist: "Artist", album: "Album")
        #expect(await service.listens(for: names) == nil)
        #expect(await service.listens(for: names) == nil)
        #expect(transport.askedNames.count == 1)
        #expect(await service.listens(for: .recordings([recording(2)])) == [recording(2): 20])
    }

    @Test func dividesLongAlbumsAndKeepsItsPace() async {
        let transport = ListenTransport()
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0.3)
        #expect(await service.listens(for: .recordings((1...450).map(recording)))?.count == 450)
        #expect(transport.asked.map(\.recordings.count) == [200, 200, 50])
        let dates = transport.asked.map(\.date)
        #expect(zip(dates, dates.dropFirst()).allSatisfy { $1.timeIntervalSince($0) >= 0.28 })
    }

    @Test(arguments: [401, 403, 429, 500]) func staysQuietAfterARefusal(status: Int) async {
        let transport = ListenTransport()
        transport.status = status
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        #expect(await service.listens(for: .recordings([recording(2)])) == nil)
        transport.status = 200
        #expect(await service.listens(for: .recordings([recording(2)])) == nil)
        #expect(transport.asked.count == 1)
    }

    @Test func waitsAsLongAsItIsTold() async throws {
        let transport = ListenTransport()
        (transport.status, transport.headers) = (429, ["X-RateLimit-Reset-In": "1"])
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        #expect(await service.listens(for: .recordings([recording(2)])) == nil)
        transport.status = 200
        try await Task.sleep(for: .seconds(1.1))
        #expect(await service.listens(for: .recordings([recording(2)])) == [recording(2): 20])
    }

    @Test func doesNotAskForAnAlbumThatWasLeft() async {
        let transport = ListenTransport()
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0.5)
        _ = await service.listens(for: .recordings([recording(2)]))
        let left = Task { await service.listens(for: .recordings([recording(3)])) }
        try? await Task.sleep(for: .milliseconds(50))
        left.cancel()
        #expect(await left.value == nil)
        #expect(transport.asked.count == 1)
    }
}
