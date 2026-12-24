import Foundation

/// How often the recordings of an album are played, and when that was asked.
public struct ListenCounts: Codable, Hashable, Sendable {
    public static let lifetime: TimeInterval = 30 * 86_400

    public var checked: Date
    public var listens: [String: Int]

    public init(checked: Date = Date(), listens: [String: Int]) {
        self.checked = checked
        self.listens = listens
    }

    public func covers(_ recordings: [String]) -> Bool { recordings.allSatisfy { listens[$0] != nil } }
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

    /// The MusicBrainz recording, when the tag of the file holds a single valid one.
    public static func recording(of song: Song) -> String? {
        song.musicBrainzId.flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
    }

    /// What to ask for. Empty when too few songs are identified to compare them.
    public static func recordings(of songs: [Song]) -> [String] {
        let known = songs.compactMap(recording)
        guard known.count >= minimumSongs, Double(known.count) >= minimumShare * Double(songs.count) else { return [] }
        return Array(Set(known)).sorted()
    }

    public static func pick(from songs: [Song], listens: [String: Int]) -> Set<String> {
        let counted = songs.compactMap { song in recording(of: song).map { (id: song.id, listens: listens[$0] ?? 0) } }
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

/// Asks ListenBrainz how often recordings are played. It gets their identifiers and nothing about the user or the server.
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
    private var pausedUntil = Date.distantPast

    /// ListenBrainz allows one call per second and wants to know which app is calling.
    public init(userAgent: String, transport: (any HTTPTransport)? = nil, pace: TimeInterval = 1) {
        self.userAgent = userAgent
        self.transport = transport ?? Self.session
        self.pace = pace
    }

    /// Nil when there is no complete answer. After a refusal it stays quiet for a while instead of asking again.
    public func listens(of recordings: [String]) async -> [String: Int]? {
        var result: [String: Int] = [:]
        for start in stride(from: 0, to: recordings.count, by: Self.batchSize) {
            let batch = Array(recordings[start..<min(start + Self.batchSize, recordings.count)])
            guard await waitForTurn(), let counts = await ask(for: batch) else { return nil }
            for recording in batch { result[recording] = counts[recording] ?? 0 }
        }
        return result
    }

    /// False when the caller is gone or ListenBrainz asked for a pause.
    private func waitForTurn() async -> Bool {
        while !Task.isCancelled, Date() >= pausedUntil {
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

    private func ask(for recordings: [String]) async -> [String: Int]? {
        var request = URLRequest(url: URL(string: "https://api.listenbrainz.org/1/popularity/recording")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try? JSONEncoder().encode(Question(recording_mbids: recordings))
        guard let (data, response) = try? await transport.data(for: request), let http = response as? HTTPURLResponse else { return nil }
        guard http.statusCode == 200 else {
            let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset-In").flatMap(TimeInterval.init)
            pausedUntil = Date().addingTimeInterval(http.statusCode == 429 ? min(max(reset ?? 60, 1), Self.refusalPause) : Self.refusalPause)
            return nil
        }
        guard let answers = try? JSONDecoder().decode([Answer].self, from: data) else { return nil }
        return Dictionary(answers.map { ($0.recording_mbid.lowercased(), $0.total_listen_count ?? 0) }) { max($0, $1) }
    }
}
