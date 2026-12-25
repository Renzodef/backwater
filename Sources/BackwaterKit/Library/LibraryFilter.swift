import Foundation

public enum LibraryKind: String, Codable, CaseIterable, Hashable, Sendable {
    case albums
    case artists
    case playlists
}

/// Listed in the order in which they are shown.
public enum LibraryFilter: Int, CaseIterable, Hashable, Sendable {
    case downloaded
    case neverPlayed
    case notPlayedLately

    /// The server does not count how often a playlist was played.
    public func applies(to kind: LibraryKind) -> Bool {
        kind != .playlists || self == .downloaded
    }
}

/// What the filters need to know besides the items themselves.
public struct LibraryFacts: Equatable, Sendable {
    public static let quietPeriod: TimeInterval = 180 * 86_400

    public var downloadedSongs: Set<String> = []
    public var downloadedAlbums: Set<String> = []
    public var downloadedArtists: Set<String> = []
    public var downloadedPlaylists: Set<String> = []
    /// Without it there is no point in suggesting filters for what was or was not played.
    public var hasPlayHistory = true
    /// Music played before this date counts as not played lately.
    public var quietSince: Date

    /// The date only changes once a day, so that equal facts stay equal.
    public init(today: Date = Date(), calendar: Calendar = .current) {
        quietSince = calendar.startOfDay(for: today).addingTimeInterval(-Self.quietPeriod)
    }
}

/// Several filters together narrow the choice down.
struct FilterRule {
    let needsDownload: Bool
    let isUnplayed: Bool
    let isQuiet: Bool

    init(_ filters: Set<LibraryFilter>) {
        needsDownload = filters.contains(.downloaded)
        isUnplayed = filters.contains(.neverPlayed)
        isQuiet = filters.contains(.notPlayedLately)
    }

    var readsAlbums: Bool { isUnplayed || isQuiet }

    func allows(isDownloaded: @autoclosure () -> Bool) -> Bool { !needsDownload || isDownloaded() }

    func allows(playCount: Int, played: Date?, quietSince: Date) -> Bool {
        (!isUnplayed || (playCount == 0 && played == nil)) && (!isQuiet || played.map { $0 < quietSince } == true)
    }
}

public extension Array where Element == Album {
    /// False when the server keeps no record of what was played.
    var hasPlayHistory: Bool { contains { ($0.playCount ?? 0) > 0 || $0.played != nil } }

    func filtered(by filters: Set<LibraryFilter>, facts: LibraryFacts) -> [Album] {
        guard !filters.isEmpty else { return self }
        let rule = FilterRule(filters)
        return filter {
            rule.allows(isDownloaded: facts.downloadedAlbums.contains($0.id))
                && rule.allows(playCount: $0.playCount ?? 0, played: $0.played, quietSince: facts.quietSince)
        }
    }

    /// Albums played often once and not heard for months. The same day always gives the same order.
    func rediscovered(facts: LibraryFacts, limit: Int = 18) -> [Album] {
        let quiet = filtered(by: [.notPlayedLately], facts: facts).sorted(by: SortChoice(key: .playCount, ascending: false)).prefix(limit * 3)
        let day = Int(facts.quietSince.timeIntervalSinceReferenceDate / 86_400)
        let order = quiet.map { album in (album, album.id.utf8.reduce(UInt64(bitPattern: Int64(day)) &* 31 &+ 7) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }) }
        return order.sorted { $0.1 < $1.1 }.prefix(limit).map(\.0)
    }
}

public extension Array where Element == Song {
    func filtered(by filters: Set<LibraryFilter>, facts: LibraryFacts) -> [Song] {
        guard !filters.isEmpty else { return self }
        let rule = FilterRule(filters)
        return filter {
            rule.allows(isDownloaded: facts.downloadedSongs.contains($0.id))
                && rule.allows(playCount: $0.playCount ?? 0, played: $0.played, quietSince: facts.quietSince)
        }
    }
}

public extension Array where Element == Artist {
    /// The plays come from the artist's albums.
    func filtered(by filters: Set<LibraryFilter>, facts: LibraryFacts, albums: [Album]) -> [Artist] {
        guard !filters.isEmpty else { return self }
        let rule = FilterRule(filters)
        let byArtist = rule.readsAlbums ? Dictionary(grouping: albums.filter { $0.artistId != nil }) { $0.artistId! } : [:]
        return filter { artist in
            guard rule.allows(isDownloaded: facts.downloadedArtists.contains(artist.id)) else { return false }
            guard rule.readsAlbums else { return true }
            guard let albums = byArtist[artist.id] else { return false }
            return rule.allows(playCount: albums.reduce(0) { $0 + ($1.playCount ?? 0) }, played: albums.compactMap(\.played).max(), quietSince: facts.quietSince)
        }
    }
}

public extension Array where Element == Playlist {
    func filtered(by filters: Set<LibraryFilter>, facts: LibraryFacts) -> [Playlist] {
        filters.contains(.downloaded) ? filter { facts.downloadedPlaylists.contains($0.id) } : self
    }
}

public extension LibraryFilter {
    /// The filters that would show something.
    static func suggestions(albums: [Album], facts: LibraryFacts) -> [LibraryFilter] {
        var result: [LibraryFilter] = []
        if !facts.downloadedSongs.isEmpty || !facts.downloadedPlaylists.isEmpty { result.append(.downloaded) }
        if facts.hasPlayHistory {
            let unplayed = albums.filtered(by: [.neverPlayed], facts: facts).count
            if unplayed > 0, unplayed < albums.count { result.append(.neverPlayed) }
            if !albums.filtered(by: [.notPlayedLately], facts: facts).isEmpty { result.append(.notPlayedLately) }
        }
        return result
    }
}
