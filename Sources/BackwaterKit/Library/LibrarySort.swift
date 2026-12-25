import Foundation

public enum AlbumSortKey: String, Codable, CaseIterable, Sendable {
    case title
    case artist
    case year
    case dateAdded
    case playCount
    case lastPlayed

    public var defaultAscending: Bool {
        switch self {
        case .title, .artist: true
        case .year, .dateAdded, .playCount, .lastPlayed: false
        }
    }
}

public enum ArtistSortKey: String, Codable, CaseIterable, Sendable {
    case name
    case dateAdded
    case albumCount

    public var defaultAscending: Bool { self == .name }
}

public enum PlaylistSortKey: String, Codable, CaseIterable, Sendable {
    case name
    case lastChanged
    case songCount

    public var defaultAscending: Bool { self == .name }
}

/// How the songs of a playlist are shown. The first two are its own order, which the server keeps.
public enum SongSortKey: String, Codable, CaseIterable, Sendable {
    case playlist
    case dateAdded
    case title
    case artist
    case album
    case year

    public var defaultAscending: Bool { self != .dateAdded }
}

public struct SortChoice<Key: Codable & Sendable & Hashable>: Codable, Hashable, Sendable {
    public var key: Key
    public var ascending: Bool

    public init(key: Key, ascending: Bool) {
        self.key = key
        self.ascending = ascending
    }
}

public enum LibrarySort {
    private static let leadingArticles = ["the ", "a ", "an ", "il ", "lo ", "la ", "i ", "gli ", "le ", "l'", "un ", "una "]

    private static let ligatures = ["æ": "ae", "œ": "oe", "ß": "ss", "ø": "o", "đ": "d", "ł": "l", "þ": "th"]

    /// Without case and accents.
    static func fold(_ name: String) -> String {
        var folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
        for (ligature, replacement) in ligatures where folded.contains(ligature) {
            folded = folded.replacingOccurrences(of: ligature, with: replacement)
        }
        return folded
    }

    public static func sortKey(_ name: String) -> String {
        let folded = fold(name)
        for article in leadingArticles where folded.hasPrefix(article) && folded.count > article.count {
            return String(folded.dropFirst(article.count))
        }
        return folded
    }

    public static func sectionTitle(_ name: String) -> String {
        guard let first = sortKey(name).first else { return "#" }
        return first.isLetter ? String(first).uppercased() : "#"
    }

    static func ordered<Element, Value: Comparable>(_ elements: [Element], ascending: Bool,
                                                    by value: (Element) -> Value?,
                                                    tie: (Element) -> String) -> [Element] {
        let keyed = elements.map { (element: $0, value: value($0), tie: sortKey(tie($0))) }
        return keyed.sorted { left, right in
            switch (left.value, right.value) {
            case let (first?, second?):
                if first != second { return ascending ? first < second : first > second }
            case (nil, .some):
                return false
            case (.some, nil):
                return true
            case (nil, nil):
                break
            }
            return left.tie.compare(right.tie, options: .numeric) == .orderedAscending
        }.map(\.element)
    }

    static func text(_ value: String?) -> NumericString? {
        guard let value, !value.isEmpty else { return nil }
        return NumericString(sortKey(value))
    }

    /// Songs with the same value stay together as on their albums. For `dateAdded` the elements come with the newest first.
    public static func songs<Element>(_ elements: [Element], by order: SortChoice<SongSortKey>, song: (Element) -> Song) -> [Element] {
        let value: (Song) -> NumericString?
        switch order.key {
        case .playlist: return order.ascending ? elements : elements.reversed()
        case .dateAdded: return order.ascending ? elements.reversed() : elements
        case .title: value = { text($0.title) }
        case .artist: value = { text($0.artist) }
        case .album: value = { text($0.album) }
        case .year: value = { song in (song.year ?? 0) > 0 ? song.year.map { NumericString(String($0)) } : nil }
        }
        let keyed = elements.map { element in
            let song = song(element)
            return (element: element, value: value(song), place: AlbumPlace(song))
        }
        return keyed.sorted { left, right in
            switch (left.value, right.value) {
            case let (first?, second?) where first != second: order.ascending ? first < second : first > second
            case (nil, .some): false
            case (.some, nil): true
            default: left.place < right.place
            }
        }.map(\.element)
    }
}

/// Where a song sits in the library: its album, and its place there.
private struct AlbumPlace: Comparable {
    let album: NumericString
    let albumID: String
    let disc: Int
    let track: Int
    let id: String

    init(_ song: Song) {
        album = NumericString(LibrarySort.sortKey(song.album ?? ""))
        albumID = song.albumId ?? ""
        disc = song.discNumber ?? 1
        track = song.track ?? 0
        id = song.id
    }

    static func < (left: AlbumPlace, right: AlbumPlace) -> Bool {
        if left.album != right.album { return left.album < right.album }
        return (left.albumID, left.disc, left.track, left.id) < (right.albumID, right.disc, right.track, right.id)
    }
}

struct NumericString: Comparable {
    let value: String

    init(_ value: String) {
        self.value = value
    }

    static func < (left: NumericString, right: NumericString) -> Bool {
        left.value.compare(right.value, options: .numeric) == .orderedAscending
    }

    static func == (left: NumericString, right: NumericString) -> Bool {
        left.value.compare(right.value, options: .numeric) == .orderedSame
    }
}

public extension Array where Element == Album {
    func sorted(by order: SortChoice<AlbumSortKey>) -> [Album] {
        let tie: (Album) -> String = { $0.sortName ?? $0.name }
        switch order.key {
        case .title:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.sortName ?? $0.name) }, tie: { $0.artist ?? "" })
        case .artist:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.artist) }, tie: tie)
        case .year:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { ($0.year ?? 0) > 0 ? $0.year : nil }, tie: tie)
        case .dateAdded:
            return LibrarySort.ordered(self, ascending: order.ascending, by: \.created, tie: tie)
        case .playCount:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { ($0.playCount ?? 0) > 0 ? $0.playCount : nil }, tie: tie)
        case .lastPlayed:
            return LibrarySort.ordered(self, ascending: order.ascending, by: \.played, tie: tie)
        }
    }
}

public extension Array where Element == Album {
    /// When the newest album of each artist arrived. The server gives no date for artists.
    var arrivals: [String: Date] {
        var result: [String: Date] = [:]
        for album in self {
            guard let created = album.created else { continue }
            for id in Set([album.artistId].compactMap { $0 } + (album.artists ?? []).map(\.id)) {
                result[id] = Swift.max(created, result[id] ?? created)
            }
        }
        return result
    }
}

public extension Array where Element == Artist {
    /// The arrivals are only needed for the order by date.
    func sorted(by order: SortChoice<ArtistSortKey>, arrivals: [String: Date] = [:]) -> [Artist] {
        switch order.key {
        case .name:
            LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.sortName ?? $0.name) }, tie: \.id)
        case .dateAdded:
            LibrarySort.ordered(self, ascending: order.ascending, by: { arrivals[$0.id] }, tie: { $0.sortName ?? $0.name })
        case .albumCount:
            LibrarySort.ordered(self, ascending: order.ascending, by: \.albumCount, tie: { $0.sortName ?? $0.name })
        }
    }
}

public extension Array where Element == Playlist {
    func sorted(by order: SortChoice<PlaylistSortKey>) -> [Playlist] {
        switch order.key {
        case .name:
            LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.name) }, tie: \.id)
        case .lastChanged:
            LibrarySort.ordered(self, ascending: order.ascending, by: \.changed, tie: \.name)
        case .songCount:
            LibrarySort.ordered(self, ascending: order.ascending, by: { $0.songCount ?? 0 }, tie: \.name)
        }
    }
}
