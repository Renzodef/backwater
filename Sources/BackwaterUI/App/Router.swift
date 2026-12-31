import Observation
import BackwaterKit
import SwiftUI

extension LibraryKind {
    var title: LocalizedStringKey {
        switch self {
        case .albums: "Albums"
        case .artists: "Artists"
        case .playlists: "Playlists"
        }
    }

    var name: String {
        switch self {
        case .albums: String(localized: "Albums")
        case .artists: String(localized: "Artists")
        case .playlists: String(localized: "Playlists")
        }
    }

    var symbol: String {
        switch self {
        case .albums: "square.stack"
        case .artists: "music.microphone"
        case .playlists: "music.note.list"
        }
    }
}

public enum Route: Hashable, Sendable {
    case album(Album)
    case artist(Artist)
    case playlist(Playlist)
    case shelf(HistoryRow)

    /// True for the same album, artist or playlist, also when one of the two knows less about it.
    func isSamePage(as other: Route) -> Bool {
        switch (self, other) {
        case (.album(let one), .album(let two)): one.id == two.id
        case (.artist(let one), .artist(let two)): one.id == two.id
        case (.playlist(let one), .playlist(let two)): one.id == two.id
        default: self == other
        }
    }
}

extension Song {
    /// Where the names under a playing song lead. Nil when the server does not say.
    var albumRoute: Route? {
        albumId.map { .album(Album(id: $0, name: album ?? "", artist: artist, artistId: artistId, coverArt: coverArt)) }
    }

    var artistRoute: Route? {
        artistId.map { .artist(Artist(id: $0, name: artist ?? "")) }
    }
}

/// What the main screen shows: which part of the library, narrowed by filters or by a search.
@MainActor
@Observable
public final class Browser {
    public var kind: LibraryKind = .albums
    public var filters: Set<LibraryFilter> = []
    public var query = ""
    public internal(set) var isSearching = false

    /// The filters that would show something. The main screen keeps them current.
    public internal(set) var suggestions: [LibraryFilter] = []

    /// Also those in use, so that each can be taken off again.
    var usefulFilters: [LibraryFilter] { LibraryFilter.allCases.filter { suggestions.contains($0) || filters.contains($0) } }

    var isShowingResults: Bool { isSearching && !needle.isEmpty }
    var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var activeFilters: Set<LibraryFilter> { filters.filter { $0.applies(to: kind) } }
}

public enum NowPlayingPanel: Hashable, Sendable {
    case artwork
    case lyrics
    case queue
}

@MainActor
@Observable
public final class Router {
    public let browser = Browser()
    public var path: [Route] = [] { didSet { if path != oldValue { endSelection() } } }
    /// The list that things are being chosen from. It ends when another page comes.
    var selection: Selection?
    /// Where the main screen starts, for pictures of a page that is already scrolled.
    public var startOffset: CGFloat = 0
    /// How much of the end of a page the player and the search field cover.
    var dockHeight: CGFloat = 0
    public var isNowPlayingPresented = false
    public var panel: NowPlayingPanel = .artwork
    /// The ticked songs while the queue is being edited.
    public var queueSelection: Set<UUID>?
    /// The buttons that move the words of the current song are open.
    public var isAligningLyrics = false
    public var playlistPickerSongs: [Song]?
    public var isSettingsPresented = false
    public var isDownloadsPresented = false
    /// Whether the search field has the keyboard. The field follows this, and this follows the field.
    var isSearchFocused = false
    /// Where the search began, to go back there when it is cancelled.
    @ObservationIgnored private var beforeSearch: (path: [Route], filters: Set<LibraryFilter>)?

    public init(kind: LibraryKind = .albums) {
        browser.kind = kind
    }

    public func open(_ route: Route) {
        isSearchFocused = false
        // The page is already there when the player goes away. Two movements at once would get in each other's way.
        var transaction = Transaction()
        transaction.disablesAnimations = isNowPlayingPresented
        withTransaction(transaction) {
            // The player may lead to the page that is already open behind it.
            if path.last?.isSamePage(as: route) != true { path.append(route) }
        }
        isNowPlayingPresented = false
    }

    /// Another part of the library with the same filters.
    public func show(_ kind: LibraryKind) {
        if kind != browser.kind { endSelection() }
        browser.kind = kind
    }

    public func toggle(_ filter: LibraryFilter) {
        if browser.filters.remove(filter) == nil { browser.filters.insert(filter) }
    }

    public func clearFilters() {
        browser.filters = []
    }

    public func requestSearch() {
        isNowPlayingPresented = false
        beginSearch()
        isSearchFocused = true
    }

    /// Results take the place of whatever is open. Coming back to the field also comes back to them.
    func beginSearch() {
        endSelection()
        if !browser.isSearching {
            beforeSearch = (path, browser.filters)
            browser.isSearching = true
        }
        // A page that slides away while the keyboard comes would leave the field below the keyboard.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { path.removeAll() }
    }

    /// The keyboard went away. Without any text the library is simply back.
    func searchFieldLeft() {
        if browser.needle.isEmpty { finishSearch() }
    }

    /// Whether there is text to take away while the search itself is on the screen, and not a page opened from it.
    var canClearSearch: Bool { !browser.query.isEmpty && path.isEmpty }

    /// Empties the field and leaves it ready for other words.
    func clearSearch() {
        browser.query = ""
        isSearchFocused = true
    }

    func cancelSearch() {
        let origin = beforeSearch
        finishSearch()
        guard path.isEmpty, let origin, origin.filters == browser.filters else { return }
        path = origin.path
    }

    /// Nothing of one account may show up in the next.
    func reset(kind: LibraryKind) {
        endSelection()
        path = []
        finishSearch()
        browser.filters = []
        browser.suggestions = []
        browser.kind = kind
        isSearchFocused = false
        isSettingsPresented = false
        isDownloadsPresented = false
        isNowPlayingPresented = false
        playlistPickerSongs = nil
    }

    private func finishSearch() {
        browser.query = ""
        browser.isSearching = false
        beforeSearch = nil
    }

    public func showNowPlaying(_ panel: NowPlayingPanel? = nil) {
        if let panel { self.panel = panel }
        isNowPlayingPresented = true
    }
}
