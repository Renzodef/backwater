import BackwaterKit
import SwiftUI

struct PlaylistsView: View {
    @Environment(AppModel.self) private var model
    @State private var isCreating = false
    @State private var newName = ""
    @State private var renaming: Playlist?
    @State private var renameText = ""
    @State private var deleting: Playlist?

    init() {}

    private var playlists: [Playlist] {
        model.isOffline ? model.downloads.index.pinnedPlaylists.values.sorted { $0.name < $1.name } : model.library.playlists
    }

    var body: some View {
        let playlists = playlists
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading("Playlists") {
                    if !model.isOffline {
                        Button("New playlist", systemImage: "plus") { isCreating = true }
                            .buttonStyle(IconButtonStyle())
                    }
                }
                if playlists.isEmpty {
                    ContentUnavailableView {
                        Label("No playlists", systemImage: "music.note.list")
                    } description: {
                        Text(model.isOffline ? "Downloaded playlists appear here." : "Playlists live on your Navidrome server, so every device sees them.")
                    } actions: {
                        if !model.isOffline {
                            Button("New playlist") { isCreating = true }
                        }
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(playlists) { playlist in
                            PlaylistRow(playlist: playlist) {
                                renameText = playlist.name
                                renaming = playlist
                            } onDelete: {
                                deleting = playlist
                            }
                            Hairline().padding(.leading, 76)
                        }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                }
            }
        }
        .refreshable { await model.library.refreshPlaylists() }
        .screenTitle("Playlists")
        .alert("New playlist", isPresented: $isCreating) {
            TextField("Name", text: $newName)
            Button("Create") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                newName = ""
                guard !name.isEmpty else { return }
                Task { _ = await model.library.createPlaylist(name: name) }
            }
            Button("Cancel", role: .cancel) { newName = "" }
        }
        .alert("Rename playlist", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                let name = renameText.trimmingCharacters(in: .whitespaces)
                guard let playlist = renaming, !name.isEmpty else { return }
                Task { _ = await model.library.rename(playlist, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this playlist?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete playlist", role: .destructive) {
                guard let playlist = deleting else { return }
                Task { _ = await model.library.delete(playlist) }
            }
        } message: {
            Text("It is removed from your server and from every device.")
        }
    }
}

private struct PlaylistRow: View {
    let playlist: Playlist
    let onRename: () -> Void
    let onDelete: () -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationLink(value: Route.playlist(playlist)) {
            HStack(spacing: Theme.Space.medium) {
                ArtworkView(id: playlist.coverArt, size: .thumbnail, cornerRadius: 4)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: Theme.Space.hair) {
                    Text(playlist.name)
                        .font(Theme.Typeface.subheading)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Text("\(playlist.songCount ?? 0) songs")
                        .font(Theme.Typeface.rowDetail)
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: Theme.Space.small)
                if model.downloads.isDownloaded(playlist: playlist) {
                    DownloadBadge(state: .downloaded).font(.footnote)
                }
            }
            .padding(.vertical, Theme.Space.small)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .contextMenu {
            Button("Play", systemImage: "play") { Task { await model.play(playlist: playlist) } }
            Button("Shuffle", systemImage: "shuffle") { Task { await model.play(playlist: playlist, shuffled: true) } }
            if !model.isOffline {
                Button("Download", systemImage: "arrow.down.circle") { Task { await model.download(playlist: playlist) } }
                Divider()
                Button("Rename", systemImage: "pencil", action: onRename)
                Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }
}

struct FavoritesView: View {
    private enum Kind: Hashable, CaseIterable {
        case songs
        case albums
        case artists

        var title: LocalizedStringKey {
            switch self {
            case .songs: "Songs"
            case .albums: "Albums"
            case .artists: "Artists"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var kind = Kind.songs

    init() {}

    var body: some View {
        @Bindable var preferences = model.preferences
        let starred = model.library.starred
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading("Favorites") {
                    switch kind {
                    case .songs: SortMenu(choice: $preferences.songSort, title: \.title, defaultAscending: \.defaultAscending)
                    case .albums: SortMenu(choice: $preferences.albumSort, title: \.title, defaultAscending: \.defaultAscending)
                    case .artists: SortMenu(choice: $preferences.artistSort, title: \.title, defaultAscending: \.defaultAscending)
                    }
                }
                HStack(spacing: Theme.Space.large) {
                    ForEach(Kind.allCases, id: \.self) { item in
                        TextTab(title: item.title, isSelected: kind == item) {
                            withAnimation(Theme.Motion.quick) { kind = item }
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.screen)
                switch kind {
                case .songs:
                    let songs = starred.songs.sorted(by: preferences.songSort)
                    if songs.isEmpty {
                        empty("No favorite songs", "Tap the heart on a song to keep it here.")
                    } else {
                        HStack(spacing: Theme.Space.medium) {
                            Button("Play", systemImage: "play.fill") { model.play(songs: songs) }
                                .buttonStyle(CapsuleActionStyle(.filled))
                            Button("Shuffle", systemImage: "shuffle") { model.play(songs: songs, shuffled: true) }
                                .buttonStyle(CapsuleActionStyle(.outlined))
                        }
                        .padding(.horizontal, Theme.Space.screen)
                        LazyVStack(spacing: 0) {
                            ForEach(songs) { song in
                                SongRow(song: song) { model.play(songs: songs, startAt: song) }
                                Hairline().padding(.leading, 56)
                            }
                        }
                        .padding(.horizontal, Theme.Space.screen)
                    }
                case .albums:
                    if starred.albums.isEmpty {
                        empty("No favorite albums", "Add an album to your favorites from its menu.")
                    } else {
                        AlbumGrid(albums: starred.albums.sorted(by: preferences.albumSort))
                    }
                case .artists:
                    if starred.artists.isEmpty {
                        empty("No favorite artists", "Add an artist to your favorites from their page.")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(starred.artists.sorted(by: preferences.artistSort)) { artist in
                                ArtistRow(artist: artist)
                            }
                        }
                        .padding(.horizontal, Theme.Space.screen)
                    }
                }
            }
        }
        .refreshable { await model.library.refreshStarred() }
        .screenTitle("Favorites")
    }

    private func empty(_ title: LocalizedStringKey, _ message: LocalizedStringKey) -> some View {
        ContentUnavailableView(title, systemImage: "heart", description: Text(message))
    }
}

struct TextTab: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(1.6)
                    .foregroundStyle(isSelected ? Theme.ink : Theme.inkSoft)
                Rectangle()
                    .fill(Theme.accent)
                    .frame(height: 2)
                    .opacity(isSelected ? 1 : 0)
            }
            .fixedSize()
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsRemoval = false

    init() {}

    var body: some View {
        let downloads = model.downloads
        let albums = downloads.index.albums
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading("Downloads") {
                    if downloads.index.count > 0 {
                        Button("Remove all", systemImage: "trash") { confirmsRemoval = true }
                            .buttonStyle(IconButtonStyle())
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.large) {
                    Figure(value: Text(downloads.index.count, format: .number), caption: "Songs")
                    Figure(value: Text(downloads.index.totalBytes, format: .byteCount(style: .file)), caption: "On this device")
                    if downloads.activeCount > 0 {
                        Figure(value: Text(downloads.activeCount, format: .number), caption: "In progress")
                    }
                }
                .padding(.horizontal, Theme.Space.screen)
                if downloads.activeCount > 0, model.isWaitingForWiFi {
                    Label("Waiting for Wi-Fi. You can allow mobile data in Settings.", systemImage: "wifi")
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkSoft)
                        .padding(.horizontal, Theme.Space.screen)
                }
                if !downloads.failed.isEmpty {
                    HStack {
                        Label("\(downloads.failed.count) downloads failed", systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(Theme.inkSoft)
                        Spacer()
                        Button("Retry") { downloads.retryFailed() }
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(Theme.Space.standard)
                    .background(Theme.raised, in: .rect(cornerRadius: Theme.Radius.card))
                    .padding(.horizontal, Theme.Space.screen)
                }
                if albums.isEmpty, downloads.activeCount == 0 {
                    ContentUnavailableView("Nothing downloaded", systemImage: "arrow.down.circle",
                                           description: Text("Download an album or a playlist to listen without a connection."))
                } else {
                    AlbumGrid(albums: albums.sorted(by: model.preferences.albumSort))
                }
            }
        }
        .screenTitle("Downloads")
        .confirmationDialog("Remove every download?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove all downloads", role: .destructive) { Task { await model.removeAllDownloads() } }
        } message: {
            Text("The music stays on your server.")
        }
    }
}

struct Figure: View {
    let value: Text
    let caption: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.hair) {
            value
                .font(Theme.Typeface.title.monospacedDigit())
                .foregroundStyle(Theme.ink)
            Eyebrow(caption)
        }
        .accessibilityElement(children: .combine)
    }
}
