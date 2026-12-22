import BackwaterKit
import Foundation
import SwiftUI

/// The rows that can sit above the library.
public enum HomeRow: String, Codable, CaseIterable, Hashable, Sendable {
    case pinned
    case recentlyPlayed
    case rediscover
    case mostPlayed

    var title: LocalizedStringKey {
        switch self {
        case .pinned: "Pinned"
        case .recentlyPlayed: "Jump back in"
        case .rediscover: "Rediscover"
        case .mostPlayed: "Most played"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .pinned: "What you choose"
        case .recentlyPlayed: "The albums you played last"
        case .rediscover: "Albums you have not heard for months"
        case .mostPlayed: "Your favorites of all time"
        }
    }
}

public struct Pin: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case album
        case artist
        case playlist
    }

    public var kind: Kind
    public var itemID: String
    public var name: String
    public var coverArt: String?

    public var id: String { "\(kind.rawValue).\(itemID)" }

    public init(_ album: Album) {
        (kind, itemID, name, coverArt) = (.album, album.id, album.name, album.coverArt)
    }

    public init(_ artist: Artist) {
        (kind, itemID, name, coverArt) = (.artist, artist.id, artist.name, artist.coverArt)
    }

    public init(_ playlist: Playlist) {
        (kind, itemID, name, coverArt) = (.playlist, playlist.id, playlist.name, playlist.coverArt)
    }
}

/// How the main screen is arranged. Items unknown to an older or newer version are ignored or added at the end.
public struct HomeLayout: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Identifiable, Sendable {
        public var row: HomeRow
        public var isShown: Bool
        public var id: HomeRow { row }
    }

    public struct Part: Codable, Equatable, Identifiable, Sendable {
        public var kind: LibraryKind
        public var isShown: Bool
        public var id: LibraryKind { kind }
    }

    public private(set) var rows: [Row]
    public private(set) var parts: [Part]
    public private(set) var opening: LibraryKind
    public private(set) var pins: [Pin]

    public init() {
        rows = HomeRow.allCases.map { Row(row: $0, isShown: $0 == .pinned) }
        parts = LibraryKind.allCases.map { Part(kind: $0, isShown: true) }
        opening = .albums
        pins = []
    }

    private enum CodingKeys: String, CodingKey {
        case rows, parts, opening, pins
    }

    private struct Stored: Codable {
        var name: String
        var isShown: Bool
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let rows = (try? values.decode([Stored].self, forKey: .rows)) ?? []
        let known = rows.compactMap { stored in HomeRow(rawValue: stored.name).map { Row(row: $0, isShown: stored.isShown) } }
        self.rows = known + self.rows.filter { row in !known.contains { $0.row == row.row } }
        let parts = (try? values.decode([Stored].self, forKey: .parts)) ?? []
        let knownParts = parts.compactMap { stored in LibraryKind(rawValue: stored.name).map { Part(kind: $0, isShown: stored.isShown) } }
        self.parts = knownParts + self.parts.filter { part in !knownParts.contains { $0.kind == part.kind } }
        if !self.parts.contains(where: \.isShown) { self.parts[0].isShown = true }
        opening = (try? values.decode(LibraryKind.self, forKey: .opening)) ?? .albums
        pins = (try? values.decode([Pin].self, forKey: .pins)) ?? []
        keepOpeningVisible()
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(rows.map { Stored(name: $0.row.rawValue, isShown: $0.isShown) }, forKey: .rows)
        try values.encode(parts.map { Stored(name: $0.kind.rawValue, isShown: $0.isShown) }, forKey: .parts)
        try values.encode(opening, forKey: .opening)
        try values.encode(pins, forKey: .pins)
    }

    public var shownRows: [HomeRow] { rows.filter(\.isShown).map(\.row) }
    public var shownKinds: [LibraryKind] { parts.filter(\.isShown).map(\.kind) }

    public mutating func setShown(_ row: HomeRow, _ value: Bool) {
        guard let index = rows.firstIndex(where: { $0.row == row }) else { return }
        rows[index].isShown = value
    }

    /// The last visible part cannot be hidden.
    public mutating func setShown(_ kind: LibraryKind, _ value: Bool) {
        guard let index = parts.firstIndex(where: { $0.kind == kind }), value || shownKinds != [kind] else { return }
        parts[index].isShown = value
        keepOpeningVisible()
    }

    public mutating func setOpening(_ kind: LibraryKind) {
        opening = kind
        setShown(kind, true)
    }

    private mutating func keepOpeningVisible() {
        if !shownKinds.contains(opening), let first = shownKinds.first { opening = first }
    }

    public mutating func moveRows(from source: IndexSet, to destination: Int) { rows.move(fromOffsets: source, toOffset: destination) }
    public mutating func moveParts(from source: IndexSet, to destination: Int) { parts.move(fromOffsets: source, toOffset: destination) }
    public mutating func movePins(from source: IndexSet, to destination: Int) { pins.move(fromOffsets: source, toOffset: destination) }

    public func isPinned(_ pin: Pin) -> Bool { pins.contains { $0.id == pin.id } }

    /// Pinning something also shows the row, otherwise nothing would seem to happen.
    public mutating func toggle(_ pin: Pin) {
        if isPinned(pin) {
            pins.removeAll { $0.id == pin.id }
        } else {
            pins.append(pin)
            setShown(.pinned, true)
        }
    }

    public mutating func removePins(at offsets: IndexSet) { pins.remove(atOffsets: offsets) }
    public mutating func forgetPins() { pins = [] }
}

/// How the albums are laid out for a cover size on the current screen.
struct Arrangement: Equatable, Sendable {
    var columns = 1
    /// One album per line with its name beside a small cover. A single column of large covers is something else.
    var isList = false
    /// Few large covers read better as one grid. Many small ones need the headings.
    var isDivided = true

    static let list = Arrangement(isList: true)
}

/// How large the covers are. Pinching moves from one to the next.
public enum CoverSize: String, CaseIterable, Codable, Sendable {
    case list
    case large
    case medium
    case small
    case wall

    var title: LocalizedStringKey {
        switch self {
        case .list: "List"
        case .large: "Large covers"
        case .medium: "Medium covers"
        case .small: "Small covers"
        case .wall: "Wall of covers"
        }
    }

    var showsNames: Bool { self == .large || self == .medium }
    var spacing: CGFloat {
        switch self {
        case .list, .large: Theme.Space.standard
        case .medium: 14
        case .small: Theme.Space.small
        case .wall: Theme.Space.tight
        }
    }

    func arrangement(width: CGFloat, layout: LayoutMode, needsRoom: Bool) -> Arrangement {
        Arrangement(columns: columns(width: width, layout: layout, needsRoom: needsRoom), isList: self == .list, isDivided: !showsNames)
    }

    /// Phones have a fixed number of columns. Wider windows fit as many as they can.
    func columns(width: CGFloat, layout: LayoutMode, needsRoom: Bool) -> Int {
        let ideal: CGFloat = switch self {
        case .list: .infinity
        case .large: 210
        case .medium: 150
        case .small: 104
        case .wall: 68
        }
        guard self != .list else { return 1 }
        if layout == .compact {
            let count = switch self {
            case .list: 1
            case .large: 2
            case .medium: 3
            case .small: 4
            case .wall: 6
            }
            // Sideways or on a wide phone there is room for more of the same size.
            let scaled = max(count, Int((width / 393 * CGFloat(count)).rounded()))
            return needsRoom && showsNames ? max(1, scaled - 1) : scaled
        }
        return max(2, Int((width + spacing) / ((needsRoom && showsNames ? ideal * 1.4 : ideal) + spacing)))
    }

    var artwork: ArtworkSize { self == .large || self == .medium ? .medium : .thumbnail }

    func zoomed(in isLarger: Bool) -> CoverSize? {
        let steps: [CoverSize] = [.large, .medium, .small, .wall]
        guard let index = steps.firstIndex(of: self) else { return nil }
        let next = index + (isLarger ? -1 : 1)
        return steps.indices.contains(next) ? steps[next] : nil
    }
}
