@testable import BackwaterKit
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

private func names(_ titles: [String], by artist: String = "Artist") -> [SongName] { titles.map { SongName(title: $0, artist: artist) } }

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
    /// What a search brings, by what was searched for.
    var results: [String: [[String: Any]]] = [:]
    var searchStatus: Int?
    var tooHard: Set<String> = []
    private var searches: [String] = []
    /// How many times it is busy before it answers.
    var busy = 0
    /// The titles that MusicBrainz has for the recordings of the album, by number of the recording.
    var printed: [(number: Int, titles: [String], album: String)] = []
    var printedStatus = 200
    /// How many times MusicBrainz says to come back, and after how long.
    var printedBusy = 0
    var comeBackAfter = "0"
    private var editions: [URLRequest] = []

    var askedEditions: [URLRequest] { lock.withLock { editions } }

    var searched: [String] { lock.withLock { searches } }

    var askedNames: [[[String: String]]] { lock.withLock { names } }

    var asked: [(request: URLRequest, recordings: [String], date: Date)] { lock.withLock { log } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if request.url?.path().contains("recording-search") == true { return try search(request) }
        if request.url?.host() == "labs.api.listenbrainz.org" { return try lookup(request) }
        if request.url?.host() == "musicbrainz.org" { return try edition(request) }
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: [String]]
        let recordings = body?["recording_mbids"] ?? []
        lock.withLock { log.append((request, recordings, Date())) }
        if lock.withLock({ busy -= 1; return busy >= 0 }) { return (Data(), HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!) }
        let answer = recordings.map { id -> [String: Any] in
            let number = Int(id.suffix(12)) ?? 0
            return ["recording_mbid": id, "total_listen_count": number == 1 ? NSNull() : number * 10 as Any, "total_user_count": 1]
        }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }

    private func search(_ request: URLRequest) throws -> (Data, URLResponse) {
        let query = (try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [[String: String]])?.first?["query"] ?? ""
        lock.withLock { searches.append(query) }
        return (try JSONSerialization.data(withJSONObject: results[query] ?? []),
                HTTPURLResponse(url: request.url!, statusCode: tooHard.contains(query) ? 503 : searchStatus ?? status, httpVersion: nil, headerFields: headers)!)
    }

    private func edition(_ request: URLRequest) throws -> (Data, URLResponse) {
        lock.withLock { editions.append(request) }
        if lock.withLock({ printedBusy -= 1; return printedBusy >= 0 }) {
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: ["Retry-After": comeBackAfter])!)
        }
        let recordings = printed.map { entry -> [String: Any] in
            let releases = entry.titles.map { ["title": entry.album, "media": [["track": [["title": $0]]]]] as [String: Any] }
            return ["id": recording(entry.number), "title": "Song", "artist-credit": [["name": "Artist"]], "releases": releases]
        }
        return (try JSONSerialization.data(withJSONObject: ["count": recordings.count, "recordings": recordings]),
                HTTPURLResponse(url: request.url!, statusCode: printedStatus, httpVersion: nil, headerFields: nil)!)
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
        let titles = names((1...10).map { "Song \($0)" }.sorted())
        #expect(PopularSongs.comparison(of: album(10, identified: 7), on: named) == .names(titles, artist: "Artist", album: "Album"))
        #expect(PopularSongs.comparison(of: album(10, identified: 7), on: Album(id: "a", name: "Album")) == nil)
        #expect(PopularSongs.comparison(of: album(10, identified: 7), on: Album(id: "a", name: "", artist: "Artist")) == nil)
        // Singles and short records too, but not by one title that every song has.
        #expect(PopularSongs.comparison(of: album(3), on: named) == .recordings((1...3).map(recording)))
        #expect(PopularSongs.comparison(of: album(1), on: named) == .recordings([recording(1)]))
        #expect(PopularSongs.comparison(of: album(2, identified: 0), on: named) == .names(names(["Song 1", "Song 2"]), artist: "Artist", album: "Album"))
        #expect(PopularSongs.comparison(of: (1...3).map { Song(id: "s\($0)", title: "Untitled") }, on: named) == nil)
        #expect(PopularSongs.comparison(of: [], on: named) == nil)
    }

    @Test func marksSongsOnSinglesAndShortRecords() {
        func stars(_ listens: Int...) -> Set<String> {
            let songs = album(listens.count)
            let counts = Dictionary(uniqueKeysWithValues: listens.enumerated().map { (recording($0.offset + 1), $0.element) })
            return PopularSongs.pick(from: songs, by: .recordings(Array(counts.keys)), listens: counts)
        }
        #expect(stars(40) == ["s1"])
        #expect(stars(9) == [])
        #expect(stars(5000, 1000) == ["s1"])
        #expect(stars(1000, 990) == ["s1", "s2"])
        #expect(stars(200, 5000, 300) == ["s2"])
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
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album"))
            == ["Song 2": 20, "Song 3": 30, "Song 4": 40, "Song 5": 50, "Lost": 0])
        #expect(transport.askedNames == [titles.map { ["artist_credit_name": "Artist", "recording_name": $0, "release_name": "Album"] }])
        #expect(transport.asked.map(\.recordings) == [(2...5).map(recording)])
    }

    @Test func comparesNothingWhenTooManyNamesAreUnknown() async {
        let transport = ListenTransport()
        transport.unknown = ["Song 2", "Song 3", "Song 4"]
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let titles = (2...6).map { "Song \($0)" }
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album")) == Dictionary(uniqueKeysWithValues: (titles + [ListenCounts.unrecognized]).map { ($0, 0) }))
        #expect(transport.asked.isEmpty)
    }

    @Test func keepsAskingForTagsWhenNamesAreRefused() async {
        let transport = ListenTransport()
        transport.namesStatus = 403
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let names = PopularSongs.Comparison.names(BackwaterKitTests.names((2...6).map { "Song \($0)" }), artist: "Artist", album: "Album")
        #expect(await service.listens(for: names) == nil)
        #expect(await service.listens(for: names) == nil)
        #expect(transport.askedNames.count == 1)
        #expect(await service.listens(for: .recordings([recording(2)])) == [recording(2): 20])
    }

    private func found(_ number: Int, _ title: String, by artist: String = "Artist", on album: String = "Album") -> [String: Any] {
        ["recording_mbid": recording(number), "recording_name": title, "artist_credit_name": artist, "release_name": album]
    }

    @Test func searchesForSongsThatAreWrittenDifferently() async {
        let transport = ListenTransport()
        transport.unknown = ["Song 6"]
        transport.results = ["Artist Song 6": [found(8, "Song 6", by: "Someone Else")], "Artist Song 6 Album": [found(8, "Song 6", by: "Someone Else"), found(9, "Song 6", on: "A Night on Stage"), found(7, "The Song 6")]]
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let titles = (2...6).map { "Song \($0)" }
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album"))
            == ["Song 2": 20, "Song 3": 30, "Song 4": 40, "Song 5": 50, "Song 6": 70])
        #expect(transport.searched == ["Artist Song 6", "Artist Song 6 Album"])
    }

    @Test func goesOnWhenALongerSearchIsTooHard() async {
        let transport = ListenTransport()
        transport.unknown = ["Song 5", "Song 6"]
        transport.results = ["Artist Song 6": [found(7, "Song 6")]]
        transport.tooHard = ["Artist Song 5 Album"]
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let titles = (2...6).map { "Song \($0)" }
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album"))
            == ["Song 2": 20, "Song 3": 30, "Song 4": 40, "Song 5": 0, "Song 6": 70])
        #expect(transport.searched == ["Artist Song 5", "Artist Song 5 Album", "Artist Song 6"])
    }

    @Test func doesWithoutTheSearchWhenEnoughIsKnown() async {
        let transport = ListenTransport()
        transport.unknown = ["Song 6"]
        transport.searchStatus = 403
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let titles = (2...6).map { "Song \($0)" }
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album"))?["Song 5"] == 50)
        // With less than that there is no answer yet, so the album is asked for again another time.
        transport.unknown = ["Song 5", "Song 6"]
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album")) == nil)
        #expect(transport.searched.count == 1)
    }

    @Test func findsTheTitlesOfAnotherEdition() async throws {
        let transport = ListenTransport()
        let titles = ["Ebbe", "Salz", "Seil I", "Seil II"]
        transport.unknown = Set(titles)
        transport.printed = [(2, ["Low Tide", "Ebbe"], "Album"), (3, ["Salt", "Salz"], "Album"), (4, ["Rope I", "Seil I"], "Album"), (5, ["Rope II", "Seil II"], "Album"), (8, ["Ebbe"], "A Night on Stage")]
        let service = ListenBrainz(userAgent: "Backwater/1", transport: transport, pace: 0)
        // "Ebbe" is on two albums, and is played as often as both together.
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album"))
            == ["Ebbe": 100, "Salz": 30, "Seil I": 40, "Seil II": 50])
        #expect(transport.searched.isEmpty)
        let request = try #require(transport.askedEditions.first)
        #expect(transport.askedEditions.count == 1)
        #expect(request.httpMethod == "GET")
        #expect(request.allHTTPHeaderFields == ["User-Agent": "Backwater/1"])
        let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        #expect(parts?.path == "/ws/2/recording")
        #expect(parts?.queryItems?.first { $0.name == "query" }?.value 
            == #"artist:"Artist" AND (release:"Album" OR recording:"Ebbe" OR recording:"Salz" OR recording:"Seil I" OR recording:"Seil II")"#)
    }

    @Test func comesBackWhenItIsTold() async {
        let transport = ListenTransport()
        let titles = ["Ebbe", "Salz", "Seil I", "Seil II"]
        transport.unknown = Set(titles)
        transport.printed = [(2, ["Ebbe"], "Album"), (3, ["Salz"], "Album"), (4, ["Seil I"], "Album"), (5, ["Seil II"], "Album")]
        transport.printedBusy = 7
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let album = PopularSongs.Comparison.names(names(titles), artist: "Artist", album: "Album")
        #expect(await service.listens(for: album)?["Seil II"] == 50)
        #expect(transport.askedEditions.count == 8)
        // Not at once when that is a long time.
        (transport.printedBusy, transport.comeBackAfter) = (1, "600")
        #expect(await service.listens(for: album) == nil)
        #expect(await service.listens(for: album) == nil)
        #expect(transport.askedEditions.count == 9)
    }

    @Test func asksForOtherEditionsOnlyWhenTooFewAreKnown() async {
        let transport = ListenTransport()
        transport.unknown = ["Song 5", "Song 6"]
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        let names = names((2...6).map { "Song \($0)" })
        #expect(await service.listens(for: .names(names, artist: "Artist", album: "Album"))?["Song 4"] == 40)
        #expect(transport.askedEditions.isEmpty)
        // Without an answer nothing is known about the album, so it is asked for again another time.
        transport.unknown = ["Song 4", "Song 5", "Song 6"]
        transport.printedStatus = 403
        #expect(await service.listens(for: .names(names, artist: "Artist", album: "Album")) == nil)
        #expect(transport.askedEditions.count == 1)
        #expect(await service.listens(for: .recordings([recording(2)])) == [recording(2): 20])
        // The search may still find them.
        transport.results = ["Artist Song 6": [found(7, "Song 6")]]
        #expect(await service.listens(for: .names(names, artist: "Artist", album: "Album"))?["Song 6"] == 70)
    }

    @Test func doesNotSearchForAWholeUnknownCollection() async {
        let transport = ListenTransport()
        let titles = (1...40).map { "Song \($0)" }
        transport.unknown = Set(titles)
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        #expect(await service.listens(for: .names(names(titles), artist: "Artist", album: "Album"))?.values.allSatisfy { $0 == 0 } == true)
        #expect(transport.searched.isEmpty)
    }

    @Test func dividesLongAlbumsAndKeepsItsPace() async {
        let transport = ListenTransport()
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0.3)
        #expect(await service.listens(for: .recordings((1...450).map(recording)))?.count == 450)
        #expect(transport.asked.map(\.recordings.count) == [200, 200, 50])
        let dates = transport.asked.map(\.date)
        #expect(zip(dates, dates.dropFirst()).allSatisfy { $1.timeIntervalSince($0) >= 0.28 })
    }

    @Test(arguments: [401, 403, 429]) func staysQuietAfterARefusal(status: Int) async {
        let transport = ListenTransport()
        transport.status = status
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        #expect(await service.listens(for: .recordings([recording(2)])) == nil)
        transport.status = 200
        #expect(await service.listens(for: .recordings([recording(2)])) == nil)
        #expect(transport.asked.count == 1)
    }

    @Test func triesAgainWhenItIsBusy() async {
        let transport = ListenTransport()
        transport.busy = 2
        let service = ListenBrainz(userAgent: "test", transport: transport, pace: 0)
        #expect(await service.listens(for: .recordings([recording(2)])) == [recording(2): 20])
        #expect(transport.asked.count == 3)
        // Not forever.
        transport.busy = 9
        #expect(await service.listens(for: .recordings([recording(2)])) == nil)
        #expect(transport.asked.count == 6)
        #expect(await service.listens(for: .recordings([recording(2)])) == nil)
        #expect(transport.asked.count == 6)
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

struct SongNamesTests {
    @Test func findsTheGuest() {
        #expect(SongNames.withoutGuest("Low Tide (feat. Ines Morrow)") == ("Low Tide", "Ines Morrow"))
        #expect(SongNames.withoutGuest("Low Tide [Ft Ines Morrow]") == ("Low Tide", "Ines Morrow"))
        #expect(SongNames.withoutGuest("Low Tide Featuring Ines Morrow") == ("Low Tide", "Ines Morrow"))
        #expect(SongNames.withoutGuest("Lift the Left Oar") == ("Lift the Left Oar", nil))
    }

    @Test func keepsSearchesShort() {
        let song = SongName(title: "Low Tide (feat. Ines)", artist: "Artist")
        #expect(SongNames.searches(for: song, albumArtist: "Artist", album: "Album") == ["Artist Low Tide", "Artist Low Tide Album"])
        #expect(SongNames.searches(for: song, albumArtist: "Artist", album: "All the Names We Gave to the Sea") == ["Artist Low Tide"])
        #expect(SongNames.searches(for: SongName(title: "+", artist: "Artist"), albumArtist: "Artist", album: "Album") == [])
    }

    @Test func dropsRemarks() {
        #expect(SongNames.withoutRemarks("Low Tide (Album Version (Explicit))") == "Low Tide")
        #expect(SongNames.withoutRemarks("[hidden track]") == "[hidden track]")
    }

    @Test func triesTheNameFromTheLibraryFirst() {
        let plain = SongNames.spellings(of: SongName(title: "Low Tide", artist: "Artist"), albumArtist: "Artist")
        #expect(plain == [.init(artist: "Artist", title: "Low Tide")])
        let guests = SongNames.spellings(of: SongName(title: "Low Tide (feat. Ines and Marea)", artist: "The Artist, Ines"), albumArtist: "Artist")
        #expect(guests.first == .init(artist: "Artist", title: "Low Tide (feat. Ines and Marea)"))
        #expect(guests.contains(.init(artist: "Artist feat. Ines & Marea", title: "Low Tide")))
        #expect(guests.contains(.init(artist: "The Artist feat. Ines", title: "Low Tide")))
        #expect(guests.contains(.init(artist: "The Artist", title: "Low Tide")))
        #expect(Set(guests).count == guests.count)
    }

    @Test(arguments: [("Feedbacker, Pt. 1", "feedbacker, Part 1", true), ("Feedbacker, Pt. 1", "feedbacker, Part 2", false),
                      ("Decline I", "Decline II", false), ("Übermensch", "Ubermensch", true), ("Don't Look", "Don’t look", true),
                      ("Low Tide (Album Version)", "Low Tide", true), ("Low Tide", "Low Tide (feat. Ines)", true), ("Low Tide", "High Water", false)])
    func tellsSongsApart(title: String, other: String, isSame: Bool) {
        let candidate = SongNames.Candidate(recording_mbid: "x", recording_name: other, artist_credit_name: "Artist feat. Ines", release_name: "Album")
        let best = SongNames.best(of: [candidate], for: SongName(title: title, artist: "Artist"), albumArtist: "Artist", album: "Album")
        #expect((best != nil) == isSame)
    }

    @Test func asksAgainAfterAnEarlierLookupByName() throws {
        func stored(_ key: String, _ count: Int = 3, lookup: Int? = nil) throws -> ListenCounts {
            let date = Date().timeIntervalSinceReferenceDate
            let version = lookup.map { #","lookup":\#($0)"# } ?? ""
            return try JSONDecoder().decode(ListenCounts.self, from: Data(#"{"checked":\#(date),"listens":{"\#(key)":\#(count)}\#(version)}"#.utf8))
        }
        #expect(try stored("Low Tide").isOutdated)
        #expect(try !stored("Low Tide").isFresh())
        #expect(try stored(recording(1)).isFresh())
        // The second version found nearly everything, so only what it did not find is asked for again.
        #expect(try stored("Low Tide", lookup: 2).isFresh())
        #expect(try stored("Low Tide", 0, lookup: 2).isOutdated)
        #expect(try stored(recording(1), 0, lookup: 2).isFresh())
        // The third version noted that it did not look at short albums.
        #expect(try stored("", 0, lookup: 3).isOutdated)
        #expect(try stored("Low Tide", 0, lookup: 3).isFresh())
        #expect(ListenCounts.nothing.isFresh())
        #expect(ListenCounts(listens: ["Low Tide": 0]).isFresh())
        #expect(ListenCounts(listens: ["Low Tide": 3]).isFresh())
        #expect(try JSONDecoder().decode(ListenCounts.self, from: JSONEncoder().encode(ListenCounts(listens: ["Low Tide": 3]))).isFresh())
    }
}
