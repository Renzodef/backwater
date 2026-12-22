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
    case albumCount

    public var defaultAscending: Bool { self == .name }
}

public enum SongSortKey: String, Codable, CaseIterable, Sendable {
    case title
    case artist
    case album
    case duration
    case dateAdded
    case playCount

    public var defaultAscending: Bool {
        switch self {
        case .title, .artist, .album: true
        case .duration, .dateAdded, .playCount: false
        }
    }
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

public extension Array where Element == Artist {
    func sorted(by order: SortChoice<ArtistSortKey>) -> [Artist] {
        switch order.key {
        case .name:
            LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.sortName ?? $0.name) }, tie: \.id)
        case .albumCount:
            LibrarySort.ordered(self, ascending: order.ascending, by: \.albumCount, tie: { $0.sortName ?? $0.name })
        }
    }
}

public extension Array where Element == Song {
    func sorted(by order: SortChoice<SongSortKey>) -> [Song] {
        let tie: (Song) -> String = { $0.title }
        switch order.key {
        case .title:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.title) }, tie: { $0.artist ?? "" })
        case .artist:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.artist) }, tie: tie)
        case .album:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { LibrarySort.text($0.album) }, tie: tie)
        case .duration:
            return LibrarySort.ordered(self, ascending: order.ascending, by: \.duration, tie: tie)
        case .dateAdded:
            return LibrarySort.ordered(self, ascending: order.ascending, by: \.created, tie: tie)
        case .playCount:
            return LibrarySort.ordered(self, ascending: order.ascending, by: { ($0.playCount ?? 0) > 0 ? $0.playCount : nil }, tie: tie)
        }
    }
}
