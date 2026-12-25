import BackwaterKit
import Foundation

/// One line of the main screen. Everything scrolls in a single list, so any line can be reached at once.
struct LibraryRow: Identifiable, Sendable {
    enum Content: Sendable {
        case heading(GroupTitle)
        case covers([Album], columns: Int)
        case album(Album)
        case artist(Artist)
        case playlist(Playlist)
    }

    let id: String
    let content: Content

    init(heading: GroupTitle, position: Int) {
        id = "heading.\(position)"
        content = .heading(heading)
    }

    init(covers albums: [Album], columns: Int) {
        id = "covers.\(columns).\(albums.first?.id ?? "")"
        content = .covers(albums, columns: columns)
    }

    init(_ album: Album) {
        id = "album." + album.id
        content = .album(album)
    }

    init(_ artist: Artist) {
        id = "artist." + artist.id
        content = .artist(artist)
    }

    init(_ playlist: Playlist) {
        id = "playlist." + playlist.id
        content = .playlist(playlist)
    }

    var albums: [Album] {
        switch content {
        case .covers(let albums, _): albums
        case .album(let album): [album]
        default: []
        }
    }
}

struct ListingInput: Equatable, Sendable {
    var kind: LibraryKind
    var filters: Set<LibraryFilter>
    var facts: LibraryFacts
    /// All albums, for the filters worth suggesting and for what is known about artists.
    var library: [Album]
    var albumSort = SortChoice(key: AlbumSortKey.dateAdded, ascending: false)
    var artistSort = SortChoice(key: ArtistSortKey.name, ascending: true)
    var playlistSort = SortChoice(key: PlaylistSortKey.name, ascending: true)
    var albums: [Album] = []
    var artists: [Artist] = []
    /// Already in order, because favorites always come first.
    var playlists: [Playlist] = []
}

/// The library in order, filtered and cut into lines. Made away from the screen, because sorting thousands of albums takes a moment.
struct Listing: Sendable {
    struct Order: Equatable, Sendable {
        var albums = SortChoice(key: AlbumSortKey.dateAdded, ascending: false)
        var artists = SortChoice(key: ArtistSortKey.name, ascending: true)
        var playlists = SortChoice(key: PlaylistSortKey.name, ascending: true)
    }

    /// A place to jump to: the first line of a month, a year or a letter.
    struct Stop: Sendable {
        var row: String
        var title: GroupTitle
        var position: Int
    }

    private(set) var kind = LibraryKind.albums
    private(set) var filters: Set<LibraryFilter> = []
    private(set) var suggestions: [LibraryFilter] = []
    private(set) var albums: [Album] = []
    private(set) var artists: [Artist] = []
    private(set) var playlists: [Playlist] = []
    private(set) var arrangement = Arrangement.list
    private(set) var order = Order()
    private(set) var rows: [LibraryRow] = []
    private(set) var stops: [Stop] = []
    /// Changes with every new arrangement, so that the screen does not compare thousands of lines.
    private(set) var revision = UUID()
    private var albumGroups: [LibraryGroup<Album>] = []
    private var positions: [String: Int] = [:]

    init() {}

    init(_ input: ListingInput, arrangement: Arrangement = .list) {
        kind = input.kind
        filters = input.filters
        suggestions = LibraryFilter.suggestions(albums: input.library, facts: input.facts)
        self.arrangement = arrangement
        order = Order(albums: input.albumSort, artists: input.artistSort, playlists: input.playlistSort)
        switch input.kind {
        case .albums:
            albums = input.albums.filtered(by: input.filters, facts: input.facts).sorted(by: input.albumSort)
            albumGroups = LibraryGroups.albums(albums, by: input.albumSort.key)
            layCovers()
        case .artists:
            let arrivals = input.artistSort.key == .dateAdded ? input.library.arrivals : [:]
            artists = input.artists.filtered(by: input.filters, facts: input.facts, albums: input.library).sorted(by: input.artistSort, arrivals: arrivals)
            lay(LibraryGroups.artists(artists, by: input.artistSort.key, arrivals: arrivals)) { $0.map { LibraryRow($0) } }
        case .playlists:
            playlists = input.playlists.filtered(by: input.filters, facts: input.facts)
            lay([LibraryGroup(title: nil, items: playlists)]) { $0.map { LibraryRow($0) } }
        }
    }

    var count: Int {
        switch kind {
        case .albums: albums.count
        case .artists: artists.count
        case .playlists: playlists.count
        }
    }

    /// Another number of covers side by side. The order stays, so this is quick enough for a pinch.
    mutating func arrange(_ arrangement: Arrangement) {
        guard arrangement != self.arrangement else { return }
        self.arrangement = arrangement
        if kind == .albums { layCovers() }
    }

    private mutating func layCovers() {
        let columns = arrangement.columns
        guard !arrangement.isList else { return lay(albumGroups) { $0.map { LibraryRow($0) } } }
        guard arrangement.isDivided, Self.needsHeadings(albumGroups) else { return layWholeGrid() }
        lay(albumGroups) { albums in
            stride(from: 0, to: albums.count, by: columns).map {
                LibraryRow(covers: Array(albums[$0..<min($0 + columns, albums.count)]), columns: columns)
            }
        }
    }

    private mutating func layWholeGrid() {
        let columns = arrangement.columns
        rows = stride(from: 0, to: albums.count, by: columns).map {
            LibraryRow(covers: Array(albums[$0..<min($0 + columns, albums.count)]), columns: columns)
        }
        stops = []
        var first = 0
        for group in albumGroups where albumGroups.count > 1 {
            if let title = group.title { stops.append(Stop(row: rows[first / columns].id, title: title, position: first / columns)) }
            first += group.items.count
        }
        finish()
    }

    private mutating func lay<Item>(_ groups: [LibraryGroup<Item>], lines: ([Item]) -> [LibraryRow]) {
        rows = []
        stops = []
        let hasHeadings = Self.needsHeadings(groups)
        for group in groups {
            let position = rows.count
            if hasHeadings, let title = group.title { rows.append(LibraryRow(heading: title, position: stops.count)) }
            rows += lines(group.items)
            if groups.count > 1, let title = group.title, position < rows.count {
                stops.append(Stop(row: rows[position].id, title: title, position: position))
            }
        }
        finish()
    }

    /// A single heading would only repeat what the order already says, and a heading for every item is noise.
    private static func needsHeadings<Item>(_ groups: [LibraryGroup<Item>]) -> Bool {
        groups.count > 1 && groups.reduce(0) { $0 + $1.items.count } >= groups.count * 2
    }

    private mutating func finish() {
        positions = Dictionary(rows.enumerated().map { ($0.element.id, $0.offset) }) { first, _ in first }
        revision = UUID()
    }

    func position(of rowID: String) -> Int? { positions[rowID] }

    func row(showing albumID: String) -> String? {
        rows.first { $0.albums.contains { $0.id == albumID } }?.id
    }

    /// The lines under each heading. Where only some sections are allowed, the last one takes what is left.
    func sections(atMost limit: Int, items: Int) -> [(title: GroupTitle?, rows: [LibraryRow])] {
        var sections: [(title: GroupTitle?, rows: [LibraryRow])] = []
        var count = 0
        for row in rows where count < items {
            if case .heading(let title) = row.content {
                if sections.count < limit { sections.append((title, [])) }
            } else {
                if sections.isEmpty { sections.append((nil, [])) }
                sections[sections.count - 1].rows.append(row)
                count += 1
            }
        }
        return sections.filter { !$0.rows.isEmpty }
    }

    /// The last heading at or before a line.
    func stop(at position: Int) -> Int? {
        var low = 0
        var high = stops.count
        while low < high {
            let middle = (low + high) / 2
            if stops[middle].position <= position { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }

    /// The album at a point of the visible lines, given as fractions of their width and height.
    func album(among visible: [String], x: CGFloat, y: CGFloat) -> Album? {
        let lines = visible.compactMap(position).sorted().map { rows[$0].albums }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let line = lines[min(lines.count - 1, max(0, Int(y * CGFloat(lines.count))))]
        return line[min(line.count - 1, max(0, Int(x * CGFloat(arrangement.columns))))]
    }
}
