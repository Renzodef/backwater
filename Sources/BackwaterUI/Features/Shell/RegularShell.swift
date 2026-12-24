import BackwaterKit
import SwiftUI

struct RegularShell: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var router = router
        @Bindable var browser = router.browser
        NavigationSplitView(columnVisibility: $router.columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 300)
        } detail: {
            NavigationStack(path: $router.path) {
                Group {
                    switch router.sidebar {
                    case .favorites: PlaylistDetailView(playlist: model.library.favorites).id(Playlist.favoritesID)
                    case .playlist(let playlist): PlaylistDetailView(playlist: playlist).id(playlist.id)
                    default: LibraryView()
                    }
                }
                .routeDestinations()
            }
        }
        .searchable(text: $browser.query, placement: .toolbar, prompt: Text("Search your music"))
        .searchFocused($isSearchFocused)
        .onChange(of: browser.needle) { _, needle in
            if !needle.isEmpty { router.beginSearch() } else if browser.isSearching { router.cancelSearch() }
        }
        // A phone-sized window may have left a search open that has no text.
        .onAppear { router.searchFieldLeft() }
        .onChange(of: isSearchFocused) { _, focused in router.isSearchFocused = focused }
        .onChange(of: router.isSearchFocused) { _, focused in isSearchFocused = focused }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let offer = model.queueElsewhere {
                ContinueRow(offer: offer)
                    .chrome(in: .rect(cornerRadius: Theme.Radius.dock))
                    .frame(maxWidth: 520)
                    .padding(.bottom, Theme.Space.small)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if model.player.currentSong != nil {
                PlayerBar(namespace: namespace)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.settle, value: model.player.currentSong == nil)
        .animation(Theme.Motion.settle, value: model.queueElsewhere)
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        List(selection: Binding { router.sidebar } set: { if let item = $0 { router.choose(item) } }) {
            Section("Library") {
                ForEach(LibraryKind.allCases, id: \.self) { kind in
                    Label(kind.title, systemImage: kind.symbol).tag(SidebarItem.kind(kind))
                }
                Label("Downloads", systemImage: "arrow.down.circle").tag(SidebarItem.downloads)
            }
            Section("Playlists") {
                Label("Favorites", systemImage: "heart").tag(SidebarItem.favorites)
                if !model.isOffline {
                    ForEach(model.library.playlists) { playlist in
                        Label {
                            Text(verbatim: playlist.name)
                        } icon: {
                            Image(systemName: "music.note.list")
                        }
                        .tag(SidebarItem.playlist(playlist))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(Text(verbatim: "Backwater"))
        .toolbar {
            ToolbarItem {
                Button("Settings", systemImage: "gearshape") { router.isSettingsPresented = true }
            }
        }
    }
}

struct PlayerBar: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let player = model.player
        if let song = player.currentSong {
            HStack(spacing: Theme.Space.large) {
                Button {
                    router.showNowPlaying()
                } label: {
                    HStack(spacing: Theme.Space.medium) {
                        ArtworkView(id: song.coverArt, size: .thumbnail, cornerRadius: 5)
                            .frame(width: 48, height: 48)
                        #if os(iOS)
                            .matchedTransitionSource(id: "nowPlaying", in: namespace)
                        #endif
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                            Text(song.artist ?? "")
                                .font(.footnote)
                                .foregroundStyle(Theme.inkSoft)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle(scale: 0.99))
                .accessibilityHint("Opens the player")

                VStack(spacing: 0) {
                    HStack(spacing: Theme.Space.small) {
                        Button("Previous", systemImage: "backward.fill") { player.previous() }
                            .buttonStyle(IconButtonStyle(size: 40))
                        PlayPauseButton(font: .title2, frame: 44)
                        Button("Next", systemImage: "forward.fill") { player.next() }
                            .buttonStyle(IconButtonStyle(size: 40))
                    }
                    .foregroundStyle(Theme.ink)
                    Scrubber(clock: player.clock, showsTimes: false) { player.seek(to: $0) }
                        .frame(height: 14)
                        .foregroundStyle(Theme.ink)
                }
                .frame(maxWidth: 420)

                HStack(spacing: Theme.Space.tight) {
                    FavoriteButton(song: song)
                    Button("Lyrics", systemImage: "text.quote") { router.showNowPlaying(.lyrics) }
                        .buttonStyle(IconButtonStyle(size: 40))
                    Button("Queue", systemImage: "list.bullet") { router.showNowPlaying(.queue) }
                        .buttonStyle(IconButtonStyle(size: 40))
                }
                .foregroundStyle(Theme.inkSoft)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.vertical, Theme.Space.small)
            .chrome(in: .rect(cornerRadius: Theme.Radius.dock))
            .padding(.horizontal, Theme.Space.medium)
            .padding(.bottom, Theme.Space.small)
        }
    }
}
