import Foundation

public enum LibraryKind: String, Codable, CaseIterable, Hashable, Sendable {
    case albums
    case artists
    case playlists
}

public enum LibraryFilter: Codable, Hashable, Sendable {
    case favorites
    case downloaded
    case neverPlayed
    case notPlayedLately
    case decade(Int)
    case genre(String)

    /// Playlists have no year, genre or heart.
    public func applies(to kind: LibraryKind) -> Bool {
        kind != .playlists || self == .downloaded
    }
}

/// What the filters need to know besides the items themselves.
public struct LibraryFacts: Equatable, Sendable {
    public static let quietPeriod: TimeInterval = 180 * 86_400

    public var favoriteSongs: Set<String> = []
    public var favoriteAlbums: Set<String> = []
    public var favoriteArtists: Set<String> = []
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

/// Filters of the same sort widen the choice (1980s or 1990s), different sorts narrow it (favorites from the 1990s).
struct FilterRule {
    var needsFavorite = false
    var needsDownload = false
    var isUnplayed = false
    var isQuiet = false
    var decades: Set<Int> = []
    var genres: Set<String> = []

    init(_ filters: Set<LibraryFilter>, kind: LibraryKind) {
        for filter in filters where filter.applies(to: kind) {
            switch filter {
            case .favorites: needsFavorite = true
            case .downloaded: needsDownload = true
            case .neverPlayed: isUnplayed = true
            case .notPlayedLately: isQuiet = true
            case .decade(let decade): decades.insert(decade)
            case .genre(let genre): genres.insert(genre.lowercased())
            }
        }
    }

    var readsAlbums: Bool { isUnplayed || isQuiet || !decades.isEmpty || !genres.isEmpty }

    func allows(isFavorite: @autoclosure () -> Bool, isDownloaded: @autoclosure () -> Bool) -> Bool {
        (!needsFavorite || isFavorite()) && (!needsDownload || isDownloaded())
    }

    func allows(year: Int?, genre: String?) -> Bool {
        (decades.isEmpty || year.map { $0 > 0 && decades.contains($0 / 10 * 10) } == true)
            && (genres.isEmpty || genre.map { genres.contains($0.lowercased()) } == true)
    }

    func allows(playCount: Int, played: Date?, quietSince: Date) -> Bool {
        (!isUnplayed || (playCount == 0 && played == nil)) && (!isQuiet || played.map { $0 < quietSince } == true)
    }
}

public extension Array where Element == Album {
    /// False when the server keeps no record of what was played.
    var hasPlayHistory: Bool { contains { ($0.playCount ?? 0) > 0 || $0.played != nil } }

    func filtered(by filters: Set<LibraryFilter>, facts: LibraryFacts) -> [Album] {
        guard !filters.isEmpty else { return self }
        let rule = FilterRule(filters, kind: .albums)
        return filter {
            rule.allows(isFavorite: facts.favoriteAlbums.contains($0.id), isDownloaded: facts.downloadedAlbums.contains($0.id))
                && rule.allows(year: $0.year, genre: $0.genre)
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
        let rule = FilterRule(filters, kind: .albums)
        return filter {
            rule.allows(isFavorite: facts.favoriteSongs.contains($0.id), isDownloaded: facts.downloadedSongs.contains($0.id))
                && rule.allows(year: $0.year, genre: $0.genre)
                && rule.allows(playCount: $0.playCount ?? 0, played: $0.played, quietSince: facts.quietSince)
        }
    }
}

public extension Array where Element == Artist {
    /// Year, genre and plays come from the artist's albums.
    func filtered(by filters: Set<LibraryFilter>, facts: LibraryFacts, albums: [Album]) -> [Artist] {
        guard !filters.isEmpty else { return self }
        let rule = FilterRule(filters, kind: .artists)
        let byArtist = rule.readsAlbums ? Dictionary(grouping: albums.filter { $0.artistId != nil }) { $0.artistId! } : [:]
        return filter { artist in
            guard rule.allows(isFavorite: facts.favoriteArtists.contains(artist.id), isDownloaded: facts.downloadedArtists.contains(artist.id)) else { return false }
            guard rule.readsAlbums else { return true }
            guard let albums = byArtist[artist.id] else { return false }
            return albums.contains { rule.allows(year: $0.year, genre: $0.genre) }
                && rule.allows(playCount: albums.reduce(0) { $0 + ($1.playCount ?? 0) }, played: albums.compactMap(\.played).max(), quietSince: facts.quietSince)
        }
    }
}

public extension Array where Element == Playlist {
    func filtered(by filters: Set<LibraryFilter>, facts: LibraryFacts) -> [Playlist] {
        filters.contains(.downloaded) ? filter { facts.downloadedPlaylists.contains($0.id) } : self
    }
}

public extension LibraryFilter {
    /// The filters that would show something, most useful first.
    static func suggestions(albums: [Album], facts: LibraryFacts, decades decadeLimit: Int = 6, genres genreLimit: Int = 8) -> [LibraryFilter] {
        var result: [LibraryFilter] = []
        // Songs with a heart have their own playlist, so they are not a reason to filter albums.
        if !facts.favoriteAlbums.isEmpty || !facts.favoriteArtists.isEmpty { result.append(.favorites) }
        if !facts.downloadedSongs.isEmpty || !facts.downloadedPlaylists.isEmpty { result.append(.downloaded) }
        if facts.hasPlayHistory {
            let unplayed = albums.filtered(by: [.neverPlayed], facts: facts).count
            if unplayed > 0, unplayed < albums.count { result.append(.neverPlayed) }
            if !albums.filtered(by: [.notPlayedLately], facts: facts).isEmpty { result.append(.notPlayedLately) }
        }
        let decades = Dictionary(grouping: albums.compactMap(\.year).filter { $0 > 0 }) { $0 / 10 * 10 }
        if decades.count > 1 {
            result += decades.sorted { ($0.value.count, $0.key) > ($1.value.count, $1.key) }.prefix(decadeLimit).map(\.key).sorted(by: >).map(LibraryFilter.decade)
        }
        let genres = Dictionary(grouping: albums.compactMap(\.genre).filter { !$0.isEmpty }) { $0.lowercased() }
        if genres.count > 1 {
            result += genres.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.prefix(genreLimit).map { .genre($0.value[0]) }
        }
        return result
    }
}
