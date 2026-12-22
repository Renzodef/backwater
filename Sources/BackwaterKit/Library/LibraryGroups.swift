import Foundation

/// The heading above a run of items that belong together in the current order.
public enum GroupTitle: Hashable, Sendable {
    case letter(String)
    case month(year: Int, month: Int)
    case year(Int)
    case unknownDate
    case neverPlayed

    /// The short label on the scrubber. Months share the label of their year, years the one of their decade.
    public var marker: String {
        switch self {
        case .letter(let letter): letter
        case .month(let year, _): Self.short(year)
        case .year(let year): Self.short(year / 10 * 10)
        case .unknownDate, .neverPlayed: "–"
        }
    }

    private static func short(_ year: Int) -> String {
        "’" + String(format: "%02d", year % 100)
    }
}

public struct LibraryGroup<Item: Sendable>: Sendable {
    /// Nil when the order has no natural headings, such as the number of plays.
    public var title: GroupTitle?
    public var items: [Item]

    public init(title: GroupTitle?, items: [Item]) {
        self.title = title
        self.items = items
    }
}

public enum LibraryGroups {
    /// Splits items that are already in order. Equal headings that are not next to each other stay apart.
    static func split<Item>(_ items: [Item], by title: (Item) -> GroupTitle?) -> [LibraryGroup<Item>] {
        var result: [LibraryGroup<Item>] = []
        for item in items {
            let title = title(item)
            if let last = result.indices.last, result[last].title == title {
                result[last].items.append(item)
            } else {
                result.append(LibraryGroup(title: title, items: [item]))
            }
        }
        return result
    }

    public static func albums(_ albums: [Album], by key: AlbumSortKey, calendar: Calendar = .current) -> [LibraryGroup<Album>] {
        split(albums) { album in
            switch key {
            case .title: letter(album.sortName ?? album.name)
            case .artist: letter(album.artist ?? "")
            case .year: album.year.flatMap { $0 > 0 ? .year($0) : nil } ?? .unknownDate
            case .dateAdded: album.created.map { month($0, calendar) } ?? .unknownDate
            case .lastPlayed: album.played.map { month($0, calendar) } ?? .neverPlayed
            case .playCount: nil
            }
        }
    }

    public static func artists(_ artists: [Artist], by key: ArtistSortKey) -> [LibraryGroup<Artist>] {
        split(artists) { key == .name ? letter($0.sortName ?? $0.name) : nil }
    }

    public static func songs(_ songs: [Song], by key: SongSortKey, calendar: Calendar = .current) -> [LibraryGroup<Song>] {
        split(songs) { song in
            switch key {
            case .title: letter(song.title)
            case .artist: letter(song.artist ?? "")
            case .album: letter(song.album ?? "")
            case .dateAdded: song.created.map { month($0, calendar) } ?? .unknownDate
            case .duration, .playCount: nil
            }
        }
    }

    private static func letter(_ name: String) -> GroupTitle { .letter(LibrarySort.sectionTitle(name)) }

    private static func month(_ date: Date, _ calendar: Calendar) -> GroupTitle {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return .month(year: parts.year ?? 0, month: parts.month ?? 1)
    }
}
