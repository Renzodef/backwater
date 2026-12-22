import Observation
import BackwaterKit
import SwiftUI

public enum AppTab: String, CaseIterable, Hashable, Sendable {
    case home
    case library
    case search

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .library: "Library"
        case .search: "Search"
        }
    }
}

public enum LibrarySection: String, CaseIterable, Hashable, Sendable {
    case artists
    case albums
    case playlists
    case favorites
    case downloads

    var title: LocalizedStringKey {
        switch self {
        case .artists: "Artists"
        case .albums: "Albums"
        case .playlists: "Playlists"
        case .favorites: "Favorites"
        case .downloads: "Downloads"
        }
    }

    var symbol: String {
        switch self {
        case .artists: "music.microphone"
        case .albums: "square.stack"
        case .playlists: "music.note.list"
        case .favorites: "heart"
        case .downloads: "arrow.down.circle"
        }
    }
}

public enum Shelf: String, Hashable, Sendable {
    case recentlyAdded
    case recentlyPlayed
    case mostPlayed
    case discover

    var title: LocalizedStringKey {
        switch self {
        case .recentlyAdded: "Recently added"
        case .recentlyPlayed: "Jump back in"
        case .mostPlayed: "Most played"
        case .discover: "Discover"
        }
    }
}

public enum Route: Hashable, Sendable {
    case album(Album)
    case artist(Artist)
    case playlist(Playlist)
    case section(LibrarySection)
    case shelf(Shelf)
}

public enum SidebarItem: Hashable, Sendable {
    case home
    case search
    case section(LibrarySection)
    case playlist(Playlist)
}

public enum NowPlayingPanel: Hashable, Sendable {
    case artwork
    case lyrics
    case queue
}

@MainActor
@Observable
public final class Router {
    public var tab: AppTab = .home
    public var homePath: [Route] = []
    public var libraryPath: [Route] = []
    public var searchPath: [Route] = []
    public var sidebar: SidebarItem? = .home
    public var detailPath: [Route] = []
    public var isNowPlayingPresented = false
    public var panel: NowPlayingPanel = .artwork
    public var playlistPickerSongs: [Song]?
    public var isSettingsPresented = false
    public var layout: LayoutMode = .compact

    public init() {}

    public func open(_ route: Route) {
        isNowPlayingPresented = false
        if layout == .regular {
            detailPath.append(route)
            return
        }
        switch tab {
        case .home: homePath.append(route)
        case .library: libraryPath.append(route)
        case .search: searchPath.append(route)
        }
    }

    public func select(_ tab: AppTab) {
        if self.tab == tab {
            switch tab {
            case .home: homePath.removeAll()
            case .library: libraryPath.removeAll()
            case .search: searchPath.removeAll()
            }
        }
        self.tab = tab
    }

    public func showNowPlaying(_ panel: NowPlayingPanel? = nil) {
        if let panel { self.panel = panel }
        isNowPlayingPresented = true
    }
}
