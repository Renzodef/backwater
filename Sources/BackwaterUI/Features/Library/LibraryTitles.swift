import BackwaterKit
import SwiftUI

extension AlbumSortKey {
    var needsHistory: Bool { self == .playCount || self == .lastPlayed }

    var title: LocalizedStringKey {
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
    var title: LocalizedStringKey {
        switch self {
        case .name: "Name"
        case .albumCount: "Number of albums"
        }
    }
}

extension SongSortKey {
    var title: LocalizedStringKey {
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
    /// The order in words, for the line under the title. Playlists come as the server lists them, so there is nothing to choose.
    func orderTitle(for kind: LibraryKind) -> LocalizedStringKey? {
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
            case .albumCount: sort.ascending ? "fewest albums" : "most albums"
            }
        case .playlists:
            return nil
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

    /// For the index beside a list, which has room for single letters.
    var letter: String? { if case .letter(let letter) = self { letter } else { nil } }
}

extension LibraryFilter {
    var title: Text {
        switch self {
        case .downloaded: Text(LocalizedStringResource("filter.downloaded", defaultValue: "Downloaded"))
        case .neverPlayed: Text("Never played")
        case .notPlayedLately: Text("Not heard lately")
        case .decade(let decade) where decade >= 2000: Text("\(String(decade))s")
        case .decade(let decade): Text("The \(String(format: "%02d", decade % 100))s")
        case .genre(let genre): Text(verbatim: genre)
        }
    }

    /// Chips keep their places while others come and go.
    var order: String {
        switch self {
        case .downloaded: "1"
        case .neverPlayed: "2"
        case .notPlayedLately: "3"
        case .decade(let decade): "4\(decade)"
        case .genre(let genre): "5\(genre)"
        }
    }
}
