import BackwaterKit
import SwiftUI

extension AlbumSortKey {
    var needsHistory: Bool { self == .playCount || self == .lastPlayed }

    var title: LocalizedStringResource {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .year: "Year"
        case .dateAdded: "Date added"
        case .playCount: "Play count"
        case .lastPlayed: "Last played"
        }
    }
}

extension ArtistSortKey {
    var title: LocalizedStringResource {
        switch self {
        case .name: "Name"
        case .dateAdded: "Date added"
        case .albumCount: "Number of albums"
        }
    }
}

extension PlaylistSortKey {
    var title: LocalizedStringResource {
        switch self {
        case .name: "Name"
        case .lastChanged: "Last changed"
        case .songCount: "Number of songs"
        }
    }
}

extension SongSortKey {
    var title: LocalizedStringResource {
        switch self {
        case .playlist: "Playlist order"
        case .dateAdded: "Date added"
        case .title: "Title"
        case .artist: "Artist"
        case .album: "Album"
        case .year: "Year"
        }
    }
}

extension SortChoice where Key == SongSortKey {
    /// The order in words, for the line above the songs.
    var title: LocalizedStringKey {
        switch key {
        case .playlist: ascending ? "Playlist order" : "Playlist order, reversed"
        case .dateAdded: ascending ? "Oldest added first" : "Latest added first"
        case .title: "Sorted by title"
        case .artist: "Sorted by artist"
        case .album: "Sorted by album"
        case .year: "Sorted by year"
        }
    }
}

extension AppModel {
    /// The order in words, for the line under the title. Nil when there is nothing to put in order.
    func orderTitle(for kind: LibraryKind) -> LocalizedStringResource? {
        switch kind {
        case .albums:
            let sort = preferences.albumSort
            return switch sort.key {
            case .title: "by title"
            case .artist: "by artist"
            case .year: sort.ascending ? "oldest first" : "newest first"
            case .dateAdded: sort.ascending ? "first arrivals" : "latest arrivals"
            case .playCount: sort.ascending ? "least played" : "most played"
            case .lastPlayed: sort.ascending ? "longest unheard" : "last played"
            }
        case .artists:
            let sort = preferences.artistSort
            return switch sort.key {
            case .name: "by name"
            case .dateAdded: sort.ascending ? "first arrivals" : "latest arrivals"
            case .albumCount: sort.ascending ? "fewest albums" : "most albums"
            }
        case .playlists:
            guard canOrderPlaylists else { return nil }
            let sort = preferences.playlistSort
            return switch sort.key {
            case .name: "by name"
            case .lastChanged: sort.ascending ? "longest unchanged" : "last changed"
            case .songCount: sort.ascending ? "fewest songs" : "most songs"
            }
        }
    }
}

extension GroupTitle {
    var text: Text { Text(verbatim: string) }

    var string: String {
        switch self {
        case .letter(let letter):
            return letter
        case .year(let year):
            return String(year)
        case .month(let year, let month):
            let calendar = Calendar.current
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return "\(month)/\(year)" }
            var style = Date.FormatStyle(capitalizationContext: .beginningOfSentence).month(.wide)
            if year != calendar.component(.year, from: .now) { style = style.year() }
            return date.formatted(style)
        case .unknownDate:
            return String(localized: "Unknown date")
        case .neverPlayed:
            return String(localized: "Never played")
        }
    }

    /// For the index in the car, which has room for single letters.
    var letter: String? { if case .letter(let letter) = self { letter } else { nil } }
}

extension LibraryFilter {
    var title: Text { Text(name) }

    var name: LocalizedStringResource {
        switch self {
        case .downloaded: LocalizedStringResource("filter.downloaded", defaultValue: "Downloaded")
        case .neverPlayed: "Never played"
        case .notPlayedLately: "Not heard lately"
        }
    }
}
