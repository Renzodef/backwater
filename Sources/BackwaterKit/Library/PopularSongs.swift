import Foundation

/// How often the songs of an album are played, and when that was asked.
public struct ListenCounts: Codable, Hashable, Sendable {
    public static let lifetime: TimeInterval = 30 * 86_400
    /// For an album that cannot be compared. Not empty, because an empty one was also written for albums without tags
    /// before their songs could be found by name.
    public static var nothing: ListenCounts { ListenCounts(listens: ["": 0]) }

    public var checked: Date
    public var listens: [String: Int]

    public init(checked: Date = Date(), listens: [String: Int]) {
        self.checked = checked
        self.listens = listens
    }

    public func covers(_ keys: [String]) -> Bool { keys.allSatisfy { listens[$0] != nil } }
    public func isFresh(at date: Date = Date()) -> Bool { date.timeIntervalSince(checked) < Self.lifetime }
}

/// Picks the songs that stand out on their own album. Where everything is played alike, picks the first one and those close to it.
public enum PopularSongs {
    static let limit = 3
    static let minimumListens = 100
    static let timesTheMedian = 1.5
    /// Fewer plays than this say more about one listener than about the song.
    static let minimumForFirst = 10
    static let closeToFirst = 0.9
    static let minimumSongs = 4
    static let minimumShare = 0.8

    /// How the songs of an album are told apart: by the recording in their tags or, without enough tags, by their names.
    public enum Comparison: Hashable, Sendable {
        case recordings([String])
        case names([String], artist: String, album: String)

        public var isByName: Bool {
            if case .names = self { true } else { false }
        }

        /// What the counts are stored under.
        public var keys: [String] {
            switch self {
            case .recordings(let recordings): recordings
            case .names(let titles, _, _): titles
            }
        }

        func key(of song: Song) -> String? {
            switch self {
            case .recordings: PopularSongs.recording(of: song)
            case .names: song.title
            }
        }
    }

    /// The MusicBrainz recording, when the tag of the file holds a single valid one.
    public static func recording(of song: Song) -> String? {
        song.musicBrainzId.flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
    }

    /// What to ask for. Nil when there are too few songs to compare, or nothing to recognize them by.
    public static func comparison(of songs: [Song], on album: Album) -> Comparison? {
        guard songs.count >= minimumSongs else { return nil }
        let known = songs.compactMap(recording)
        if known.count >= minimumSongs, isEnough(known.count, of: songs.count) { return .recordings(Array(Set(known)).sorted()) }
        let titles = Set(songs.map(\.title)).subtracting([""]).sorted()
        guard titles.count >= minimumSongs, let artist = album.artist, !artist.isEmpty, !album.name.isEmpty else { return nil }
        return .names(titles, artist: artist, album: album.name)
    }

    static func isEnough(_ known: Int, of all: Int) -> Bool { Double(known) >= minimumShare * Double(all) }

    public static func pick(from songs: [Song], by comparison: Comparison, listens: [String: Int]) -> Set<String> {
        // A name that comes twice, like an interlude, counts once.
        var seen: Set<String> = []
        let counted = songs.compactMap { song in
            comparison.key(of: song).flatMap { seen.insert($0).inserted ? (id: song.id, listens: listens[$0] ?? 0) : nil }
        }
        guard !counted.isEmpty else { return [] }
        let sorted = counted.map(\.listens).sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? Double(sorted[middle - 1] + sorted[middle]) / 2 : Double(sorted[middle])
        let standing = counted.filter { $0.listens >= minimumListens && Double($0.listens) >= timesTheMedian * median }
        let first = sorted[sorted.count - 1]
        let close = counted.filter { first >= minimumForFirst && Double($0.listens) >= closeToFirst * Double(first) }
        return Set((standing.isEmpty ? close : standing).sorted { $0.listens > $1.listens }.prefix(limit).map(\.id))
    }
}

/// Asks ListenBrainz how often songs are played. It gets their identifiers, or their names when they have none,
/// and nothing about the user or the server.
public actor ListenBrainz {
    static let batchSize = 200
    static let refusalPause: TimeInterval = 3600

    private let userAgent: String
    private let transport: any HTTPTransport
    private let pace: TimeInterval
    private var nextCall = Date.distantPast
    /// Keeps no cookies, so one question cannot be tied to the next.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()
    /// By address, because the two questions go to different places.
    private var pausedUntil: [URL: Date] = [:]
    private static let popularity = URL(string: "https://api.listenbrainz.org/1/popularity/recording")!
    private static let names = URL(string: "https://labs.api.listenbrainz.org/acrr-lookup/json")!

    /// ListenBrainz allows one call per second and wants to know which app is calling.
    public init(userAgent: String, transport: (any HTTPTransport)? = nil, pace: TimeInterval = 1) {
        self.userAgent = userAgent
        self.transport = transport ?? Self.session
        self.pace = pace
    }

    /// Nil when there is no complete answer. After a refusal it stays quiet for a while instead of asking again.
    public func listens(for comparison: PopularSongs.Comparison) async -> [String: Int]? {
        switch comparison {
        case .recordings(let recordings): return await listens(of: recordings)
        case .names(let titles, let artist, let album):
            guard let found = await recordings(named: titles, artist: artist, album: album) else { return nil }
            var result = Dictionary(uniqueKeysWithValues: titles.map { ($0, 0) })
            // With too many songs unknown the others prove little, so nothing stands out.
            guard PopularSongs.isEnough(found.count, of: titles.count) else { return result }
            guard let counts = await listens(of: Set(found.values).sorted()) else { return nil }
            for (title, recording) in found { result[title] = counts[recording] ?? 0 }
            return result
        }
    }

    private func listens(of recordings: [String]) async -> [String: Int]? {
        var result: [String: Int] = [:]
        for batch in batches(recordings) {
            guard let answers = await ask(Self.popularity, Question(recording_mbids: batch), as: [Answer].self) else { return nil }
            let counts = Dictionary(answers.map { ($0.recording_mbid.lowercased(), $0.total_listen_count ?? 0) }) { max($0, $1) }
            for recording in batch { result[recording] = counts[recording] ?? 0 }
        }
        return result
    }

    /// The recording behind each name. Names that ListenBrainz does not know are left out.
    private func recordings(named titles: [String], artist: String, album: String) async -> [String: String]? {
        var result: [String: String] = [:]
        for batch in batches(titles) {
            let names = batch.map { Name(artist_credit_name: artist, recording_name: $0, release_name: album) }
            guard let answers = await ask(Self.names, names, as: [Match].self) else { return nil }
            for match in answers where batch.indices.contains(match.index) { result[batch[match.index]] = match.recording_mbid.lowercased() }
        }
        return result
    }

    private func batches(_ items: [String]) -> [[String]] {
        stride(from: 0, to: items.count, by: Self.batchSize).map { Array(items[$0..<min($0 + Self.batchSize, items.count)]) }
    }

    /// False when the caller is gone or ListenBrainz asked for a pause.
    private func waitForTurn(_ url: URL) async -> Bool {
        while !Task.isCancelled, Date() >= pausedUntil[url] ?? .distantPast {
            let wait = nextCall.timeIntervalSinceNow
            guard wait > 0 else {
                nextCall = Date().addingTimeInterval(pace)
                return true
            }
            try? await Task.sleep(for: .seconds(wait))
        }
        return false
    }

    private struct Question: Encodable { var recording_mbids: [String] }
    private struct Answer: Decodable {
        var recording_mbid: String
        var total_listen_count: Int?
    }

    private struct Name: Encodable {
        var artist_credit_name: String
        var recording_name: String
        var release_name: String
    }
    private struct Match: Decodable {
        /// Which of the names it answers.
        var index: Int
        var recording_mbid: String
    }

    private func ask<Response: Decodable>(_ url: URL, _ question: some Encodable, as type: Response.Type) async -> Response? {
        guard await waitForTurn(url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try? JSONEncoder().encode(question)
        guard let (data, response) = try? await transport.data(for: request), let http = response as? HTTPURLResponse else { return nil }
        guard http.statusCode == 200 else {
            let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset-In").flatMap(TimeInterval.init)
            pausedUntil[url] = Date().addingTimeInterval(http.statusCode == 429 ? min(max(reset ?? 60, 1), Self.refusalPause) : Self.refusalPause)
            return nil
        }
        return try? JSONDecoder().decode(type, from: data)
    }
}
