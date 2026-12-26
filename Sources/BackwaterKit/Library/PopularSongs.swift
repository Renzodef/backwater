import Foundation

/// How often the songs of an album are played, and when that was asked.
public struct ListenCounts: Codable, Hashable, Sendable {
    public static let lifetime: TimeInterval = 30 * 86_400
    /// For an album that cannot be compared. Not empty, because an empty one was also written for albums without tags
    /// before their songs could be found by name.
    public static var nothing: ListenCounts { ListenCounts(listens: [unrecognized: 0]) }

    /// Stands among the titles of an album whose songs are not known well enough to compare them.
    static let unrecognized = ""

    public var isRecognized: Bool { listens[Self.unrecognized] == nil }

    /// Goes up when songs without tags are found in a better way.
    static let currentLookup = 4

    public var checked: Date
    public var listens: [String: Int]
    private var lookup: Int?

    public init(checked: Date = Date(), listens: [String: Int]) {
        self.checked = checked
        self.listens = listens
        lookup = Self.currentLookup
    }

    public func covers(_ keys: [String]) -> Bool { keys.allSatisfy { listens[$0] != nil } }
    public func isFresh(at date: Date = Date()) -> Bool { !isOutdated && date.timeIntervalSince(checked) < Self.lifetime }

    /// Songs were looked up by name by an earlier version, which found fewer of them.
    public var isOutdated: Bool {
        guard lookup != Self.currentLookup, listens.keys.contains(where: { UUID(uuidString: $0) == nil }) else { return false }
        switch lookup {
        // Only albums it did not recognize at all can be found better.
        case 2: return listens.values.allSatisfy { $0 == 0 }
        // It did not look at albums with fewer than four songs.
        case 3: return listens.keys.elementsEqual([Self.unrecognized])
        default: return true
        }
    }
}

/// Picks the songs that stand out on their own album. Where everything is played alike, picks the first one and those close to it.
public enum PopularSongs {
    static let limit = 3
    static let minimumListens = 100
    static let timesTheMedian = 1.5
    /// Fewer plays than this say more about one listener than about the song.
    static let minimumForFirst = 10
    static let closeToFirst = 0.9
    /// So many different titles make an album recognizable. A shorter one needs all of its titles to be different.
    static let minimumTitles = 4
    static let minimumShare = 0.8
    /// A song that cannot be found even by searching is hardly a famous one, so fewer are enough.
    static let minimumShareByName = 0.6

    /// How the songs of an album are told apart: by the recording in their tags or, without enough tags, by their names.
    public enum Comparison: Hashable, Sendable {
        case recordings([String])
        case names([SongName], artist: String, album: String)

        public var isByName: Bool {
            if case .names = self { true } else { false }
        }

        /// What the counts are stored under.
        public var keys: [String] {
            switch self {
            case .recordings(let recordings): recordings
            case .names(let names, _, _): names.map(\.title)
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

    /// What to ask for. Nil when there is nothing to recognize the songs by.
    public static func comparison(of songs: [Song], on album: Album) -> Comparison? {
        guard !songs.isEmpty else { return nil }
        let known = songs.compactMap(recording)
        if isEnough(known.count, of: songs.count) { return .recordings(Array(Set(known)).sorted()) }
        guard let artist = album.artist, !artist.isEmpty, !album.name.isEmpty else { return nil }
        var seen: Set<String> = [""]
        let names = songs.filter { seen.insert($0.title).inserted }.map { song in
            SongName(title: song.title, artist: song.artist.flatMap { $0.isEmpty ? nil : $0 } ?? artist)
        }
        guard names.count >= min(minimumTitles, songs.count) else { return nil }
        return .names(names.sorted { $0.title < $1.title }, artist: artist, album: album.name)
    }

    static func isEnough(_ known: Int, of all: Int, share: Double = minimumShare) -> Bool { Double(known) >= share * Double(all) }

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
/// and nothing about the user or the server. MusicBrainz, its sister service, helps with albums it does not recognize,
/// and knows the pages of artists and albums on Rate Your Music.
public actor ListenBrainz {
    static let batchSize = 200
    static let refusalPause: TimeInterval = 3600
    /// After trouble on their side, which is usually over soon.
    static let troublePause: TimeInterval = 300
    static let attempts = 3
    /// MusicBrainz turns away every other question when it is busy, and says to come back in a second.
    static let attemptsWhenInvited = 10
    static let longestInvitation: TimeInterval = 5
    /// Songs of one album to search for one by one. With more unknown than this the album is not on ListenBrainz.
    static let searchLimit = 30

    let userAgent: String
    let transport: any HTTPTransport
    private let pace: TimeInterval
    private var nextCall = Date.distantPast
    /// Keeps no cookies, so one question cannot be tied to the next.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()
    /// By address, because the questions go to different places.
    private var pausedUntil: [URL: Date] = [:]
    private static let popularity = URL(string: "https://api.listenbrainz.org/1/popularity/recording")!
    private static let names = URL(string: "https://labs.api.listenbrainz.org/acrr-lookup/json")!
    private static let search = URL(string: "https://labs.api.listenbrainz.org/recording-search/json")!
    private static let editions = URL(string: "https://musicbrainz.org/ws/2/recording")!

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
        case .names(let names, let artist, let album):
            guard let found = await recordings(of: names, artist: artist, album: album) else { return nil }
            var result = Dictionary(uniqueKeysWithValues: names.map { ($0.title, 0) })
            // With too many songs unknown the others prove little, so nothing stands out.
            guard PopularSongs.isEnough(found.count, of: names.count, share: PopularSongs.minimumShareByName) else {
                result[ListenCounts.unrecognized] = 0
                return result
            }
            guard let counts = await listens(of: found.values.reduce(into: Set()) { $0.formUnion($1) }.sorted()) else { return nil }
            for (title, recordings) in found { result[title] = recordings.reduce(0) { $0 + (counts[$1] ?? 0) } }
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

    /// The recordings behind each title. Songs that nobody knows are left out.
    private func recordings(of names: [SongName], artist: String, album: String) async -> [String: Set<String>]? {
        guard var result = await lookUp(names, artist: artist, album: album)?.mapValues({ [$0] as Set }) else { return nil }
        var missing: [SongName] { names.filter { result[$0.title] == nil } }
        var isEnough: Bool { PopularSongs.isEnough(result.count, of: names.count, share: PopularSongs.minimumShareByName) }
        guard missing.count <= Self.searchLimit else { return result }
        var isAnswered = true
        if !isEnough {
            if let editions = await editions(of: album, by: artist, with: missing) {
                for name in missing {
                    let found = SongNames.recordings(in: editions, of: name, albumArtist: artist, album: album)
                    if !found.isEmpty { result[name.title] = found }
                }
            } else {
                isAnswered = false
            }
        }
        for name in missing {
            guard let found = await search(name, artist: artist, album: album) else {
                return PopularSongs.isEnough(result.count, of: names.count) ? result : nil
            }
            if let recording = found.first?.recording_mbid.lowercased() { result[name.title] = [recording] }
        }
        return isAnswered || isEnough ? result : nil
    }

    /// ListenBrainz knows a song by one title only. MusicBrainz also has those printed on other editions, for example in another language.
    /// One question brings the whole album, and what else the artist released under the same titles.
    private func editions(of album: String, by artist: String, with names: [SongName]) async -> [SongNames.Candidate]? {
        let wanted = ["release:\(Self.quoted(album))"] + names.map { "recording:\(Self.quoted($0.title))" }
        let request = URLRequest(url: Self.editions.appending(queryItems: [
            URLQueryItem(name: "query", value: "artist:\(Self.quoted(artist)) AND (\(wanted.joined(separator: " OR ")))"),
            URLQueryItem(name: "limit", value: "100"),
            URLQueryItem(name: "fmt", value: "json")
        ]))
        return await ask(request, at: Self.editions, as: Editions.self)?.candidates
    }

    static func quoted(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// One question for the whole album, with every likely spelling. Finds only names written the same way.
    private func lookUp(_ names: [SongName], artist: String, album: String) async -> [String: String]? {
        let rows = names.flatMap { name in SongNames.spellings(of: name, albumArtist: artist).map { (title: name.title, spelling: $0) } }
        var result: [String: String] = [:]
        for batch in batches(rows) {
            let question = batch.map { Name(artist_credit_name: $0.spelling.artist, recording_name: $0.spelling.title, release_name: album) }
            guard let answers = await ask(Self.names, question, as: [Match].self) else { return nil }
            for match in answers.sorted(by: { $0.index < $1.index }) where batch.indices.contains(match.index) {
                let title = batch[match.index].title
                if result[title] == nil { result[title] = match.recording_mbid.lowercased() }
            }
        }
        return result
    }

    /// Finds one song that is written differently. Empty when there is none, nil without an answer.
    private func search(_ name: SongName, artist: String, album: String) async -> [SongNames.Candidate]? {
        for (index, query) in SongNames.searches(for: name, albumArtist: artist, album: album).enumerated() {
            guard let answers = await ask(Self.search, [Search(query: query)], as: [SongNames.Candidate].self, isExtra: index > 0) else {
                // It answered a moment ago, so this one was only too hard.
                return index > 0 && !Task.isCancelled ? [] : nil
            }
            if let best = SongNames.best(of: answers, for: name, albumArtist: artist, album: album) { return [best] }
        }
        return []
    }

    private func batches<Item>(_ items: [Item]) -> [[Item]] {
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
    private struct Search: Encodable { var query: String }
    private struct Match: Decodable {
        /// Which of the names it answers.
        var index: Int
        var recording_mbid: String
    }

    /// The songs of an album, each with the releases it is on.
    private struct Editions: Decodable {
        struct Recording: Decodable {
            var id: String
            var credits: [Credit]
            var releases: [Release]?

            enum CodingKeys: String, CodingKey { case id, releases, credits = "artist-credit" }
        }
        struct Credit: Decodable { var name: String }
        struct Release: Decodable {
            var title: String
            var media: [Medium]?
        }
        struct Medium: Decodable { var track: [Track]? }
        struct Track: Decodable { var title: String }

        var recordings: [Recording]

        var candidates: [SongNames.Candidate] {
            recordings.flatMap { recording in
                let artist = recording.credits.map(\.name).joined(separator: " ")
                return (recording.releases ?? []).flatMap { release in
                    (release.media ?? []).flatMap { $0.track ?? [] }.map {
                        SongNames.Candidate(recording_mbid: recording.id, recording_name: $0.title, artist_credit_name: artist, release_name: release.title)
                    }
                }
            }
        }
    }

    /// An extra question gets one chance, and trouble with it says nothing about the others.
    private func ask<Response: Decodable>(_ url: URL, _ question: some Encodable, as type: Response.Type, isExtra: Bool = false) async -> Response? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(question)
        return await ask(request, at: url, as: type, isExtra: isExtra)
    }

    func ask<Response: Decodable>(_ request: URLRequest, at url: URL, as type: Response.Type, isExtra: Bool = false) async -> Response? {
        var request = request
        request.timeoutInterval = 15
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for attempt in 1...Self.attemptsWhenInvited {
            guard await waitForTurn(url), let (data, response) = try? await transport.data(for: request),
                  let http = response as? HTTPURLResponse else { return nil }
            switch http.statusCode {
            case 200:
                return try? JSONDecoder().decode(type, from: data)
            case 404:
                // This one is unknown there, which says nothing about the next.
                return nil
            case 429:
                let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset-In").flatMap(TimeInterval.init)
                return pause(url, for: min(max(reset ?? 60, 1), Self.refusalPause))
            case 500...:
                if isExtra { return nil }
                // One busy moment should not cost an album its stars.
                let invitation = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
                if let invitation, invitation > Self.longestInvitation { return pause(url, for: min(invitation, Self.refusalPause)) }
                guard attempt < (invitation == nil ? Self.attempts : Self.attemptsWhenInvited) else { return pause(url, for: Self.troublePause) }
                try? await Task.sleep(for: .seconds(invitation ?? pace * 2 * Double(attempt)))
            default:
                return pause(url, for: Self.refusalPause)
            }
        }
        return nil
    }

    private func pause<Response>(_ url: URL, for time: TimeInterval) -> Response? {
        pausedUntil[url] = Date().addingTimeInterval(time)
        return nil
    }
}
