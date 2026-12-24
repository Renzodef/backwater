import Foundation

public enum SearchHit: Identifiable, Hashable, Sendable {
    case artist(Artist)
    case album(Album)
    case playlist(Playlist)
    case song(Song)

    public var id: String {
        switch self {
        case .artist(let artist): "artist." + artist.id
        case .album(let album): "album." + album.id
        case .playlist(let playlist): "playlist." + playlist.id
        case .song(let song): "song." + song.id
        }
    }

    public var name: String {
        switch self {
        case .artist(let artist): artist.name
        case .album(let album): album.name
        case .playlist(let playlist): playlist.name
        case .song(let song): song.title
        }
    }

    var artistName: String {
        switch self {
        case .artist, .playlist: ""
        case .album(let album): album.artist ?? ""
        case .song(let song): song.artist ?? ""
        }
    }

    /// True for the artist, and for an album or a song of the artist.
    public func isBy(_ artist: String) -> Bool {
        let wanted = SearchIndex.fold(artist)
        if case .artist(let own) = self { return SearchIndex.fold(own.name).contains(wanted) }
        return SearchIndex.fold(artistName).contains(wanted)
    }

    var kindRank: Int {
        switch self {
        case .artist: 3
        case .playlist: 2
        case .album: 1
        case .song: 0
        }
    }

    var playCount: Int {
        switch self {
        case .artist, .playlist: 0
        case .album(let album): album.playCount ?? 0
        case .song(let song): song.playCount ?? 0
        }
    }
}

/// The names of the library, prepared once so that results follow every letter.
public struct SearchIndex: Sendable {
    private struct Entry: Sendable {
        var hit: SearchHit
        var name: String
        var artist: String
    }

    private static let limits = [3: 8, 2: 8, 1: 24, 0: 40]

    private var entries: [Entry]
    private var known: Set<String>

    public init(artists: [Artist] = [], albums: [Album] = [], playlists: [Playlist] = [], songs: [Song] = []) {
        entries = []
        known = []
        entries.reserveCapacity(artists.count + albums.count + playlists.count + songs.count)
        artists.forEach { add(.artist($0)) }
        albums.forEach { add(.album($0)) }
        playlists.forEach { add(.playlist($0)) }
        songs.forEach { add(.song($0)) }
    }

    private mutating func add(_ hit: SearchHit) {
        guard known.insert(hit.id).inserted else { return }
        entries.append(Entry(hit: hit, name: Self.fold(hit.name), artist: Self.fold(hit.artistName)))
    }

    /// `extra` are answers of the server. The ones this index does not recognize go last, or are left out
    /// when they were answers to another search.
    public func hits(for text: String, extra: SearchResults = SearchResults(), trustsExtra: Bool = true) -> [SearchHit] {
        let query = Self.fold(text)
        guard !query.isEmpty else { return [] }
        let words = query.split(separator: " ").map { " " + $0 }
        var all = self
        let own = entries.count
        extra.artists.forEach { all.add(.artist($0)) }
        extra.albums.forEach { all.add(.album($0)) }
        extra.songs.forEach { all.add(.song($0)) }
        var scored: [(score: Int, entry: Entry)] = []
        for (position, entry) in all.entries.enumerated() {
            if let score = Self.score(entry, query, words) ?? (position >= own && trustsExtra ? 1 : nil) { scored.append((score, entry)) }
        }
        scored.sort { left, right in
            if left.score != right.score { return left.score > right.score }
            if left.entry.hit.kindRank != right.entry.hit.kindRank { return left.entry.hit.kindRank > right.entry.hit.kindRank }
            if left.entry.hit.playCount != right.entry.hit.playCount { return left.entry.hit.playCount > right.entry.hit.playCount }
            if left.entry.name != right.entry.name { return left.entry.name < right.entry.name }
            return left.entry.hit.id < right.entry.hit.id
        }
        var counts: [Int: Int] = [:]
        return scored.compactMap { item in
            let rank = item.entry.hit.kindRank
            counts[rank, default: 0] += 1
            return counts[rank]! <= Self.limits[rank]! ? item.entry.hit : nil
        }
    }

    /// The name that sounds most like this one, for words that were heard a little wrong. Nil when none is close.
    public func closest(to text: String, where isWanted: (SearchHit) -> Bool = { _ in true }) -> SearchHit? {
        let query = Array(Self.fold(text).filter { $0 != " " })
        guard query.count > 3 else { return nil }
        let allowed = query.count / 4
        var best: (distance: Int, hit: SearchHit)?
        for entry in entries where isWanted(entry.hit) {
            let name = Array(entry.name.filter { $0 != " " })
            guard abs(name.count - query.count) <= allowed else { continue }
            let distance = Self.distance(name, query)
            guard distance <= allowed, distance < best?.distance ?? .max || (distance == best?.distance && entry.hit.kindRank > best!.hit.kindRank) else { continue }
            best = (distance, entry.hit)
        }
        return best?.hit
    }

    /// How many letters have to be added, removed or replaced.
    private static func distance(_ left: [Character], _ right: [Character]) -> Int {
        var row = Array(0...right.count)
        for (i, a) in left.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, b) in right.enumerated() {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (a == b ? 0 : 1))
                diagonal = above
            }
        }
        return row[right.count]
    }

    private static func score(_ entry: Entry, _ query: String, _ words: [String]) -> Int? {
        if entry.name == query { return 100 }
        if entry.name.hasPrefix(query) { return 80 }
        let name = " " + entry.name
        if name.contains(" " + query) { return 60 }
        if words.allSatisfy(name.contains) { return 50 }
        if query.count > 1, entry.name.contains(query) { return 40 }
        let everything = name + " " + entry.artist
        guard words.allSatisfy(everything.contains) else { return nil }
        return words.contains(where: name.contains) ? 30 : 20
    }

    /// Without case, accents and punctuation. A name made only of signs keeps them.
    static func fold(_ text: String) -> String {
        let plain = LibrarySort.fold(text)
        let words = plain.split { !$0.isLetter && !$0.isNumber }
        return words.isEmpty ? plain : words.joined(separator: " ")
    }

    /// Where the search text appears in a name, preferring the start of a word.
    public static func highlight(_ text: String, in name: String) -> Range<String.Index>? {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var first: Range<String.Index>?
        var start = name.startIndex
        while start < name.endIndex, let range = name.range(of: query, options: options, range: start..<name.endIndex), !range.isEmpty {
            if range.lowerBound == name.startIndex || !name[name.index(before: range.lowerBound)].isLetter { return range }
            first = first ?? range
            start = name.index(after: range.lowerBound)
        }
        return first
    }
}
