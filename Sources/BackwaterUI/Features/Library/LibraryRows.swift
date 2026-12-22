import BackwaterKit
import SwiftUI

struct LibraryRows: View, Equatable {
    let listing: Listing
    let size: CoverSize
    let pinch: Pinch

    nonisolated static func == (left: Self, right: Self) -> Bool {
        left.listing.revision == right.listing.revision && left.size == right.size
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(listing.rows) { row in
                LibraryRowView(row: row, listing: listing, size: size, pinch: pinch)
            }
        }
        .scrollTargetLayout()
    }
}

private struct LibraryRowView: View {
    let row: LibraryRow
    let listing: Listing
    let size: CoverSize
    let pinch: Pinch

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        content
            .padding(.horizontal, Theme.Space.screen)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch row.content {
        case .heading(let title):
            title.text
                .font(Theme.Typeface.heading)
                .foregroundStyle(Theme.ink)
                .padding(.top, Theme.Space.standard)
                .padding(.bottom, Theme.Space.small)
                .accessibilityAddTraits(.isHeader)
        case .covers(let albums, let columns):
            HStack(alignment: .top, spacing: size.spacing) {
                ForEach(albums) { album in
                    AlbumTile(album: album, showsName: size.showsNames, artwork: size.artwork, cornerRadius: size == .wall ? 3 : 5) {
                        if !pinch.blocksTaps { router.open(.album(album)) }
                    }
                    .frame(maxWidth: .infinity)
                }
                // Keeps the last covers of a group as large as the others.
                ForEach(albums.count..<max(columns, albums.count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
            .padding(.bottom, size.showsNames ? Theme.Space.standard + 2 : size.spacing)
        case .album(let album):
            AlbumListRow(album: album)
        case .artist(let artist):
            ArtistRow(artist: artist)
        case .song(let song):
            VStack(spacing: 0) {
                SongRow(song: song) { model.play(from: song, in: listing.songs) }
                Hairline().padding(.leading, 56)
            }
        case .playlist(let playlist):
            PlaylistRow(playlist: playlist)
        }
    }
}

struct AlbumTile: View {
    let album: Album
    var showsName = true
    var artwork = ArtworkSize.medium
    var cornerRadius: CGFloat = 5
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkView(id: album.coverArt, size: artwork, cornerRadius: cornerRadius)
                if showsName {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(album.name)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.ink)
                        Text(album.artist ?? "")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                    .lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .contextMenu { AlbumMenuItems(album: album) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(album.name), \(album.artist ?? "")"))
    }
}

struct AlbumListRow: View {
    let album: Album

    var body: some View {
        NavigationLink(value: Route.album(album)) {
            VStack(spacing: 0) {
                HStack(spacing: Theme.Space.medium) {
                    ArtworkView(id: album.coverArt, size: .thumbnail, cornerRadius: 4)
                        .frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: Theme.Space.hair) {
                        Text(album.name)
                            .font(Theme.Typeface.rowTitle)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Text(album.artist ?? "")
                            .font(Theme.Typeface.rowDetail)
                            .foregroundStyle(Theme.inkSoft)
                            .lineLimit(1)
                    }
                    Spacer(minLength: Theme.Space.small)
                    if let year = album.year, year > 0 {
                        Text(verbatim: String(year))
                            .font(Theme.Typeface.numeric)
                            .foregroundStyle(Theme.inkFaint)
                    }
                }
                .padding(.vertical, Theme.Space.small)
                Hairline().padding(.leading, 72)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .contextMenu { AlbumMenuItems(album: album) }
    }
}

struct ArtistRow: View {
    let artist: Artist

    var body: some View {
        NavigationLink(value: Route.artist(artist)) {
            HStack(spacing: Theme.Space.medium) {
                ArtworkView(id: artist.coverArt, size: .thumbnail, isCircle: true)
                    .frame(width: 48, height: 48)
                Text(artist.name)
                    .font(Theme.Typeface.rowTitle)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: Theme.Space.small)
                if let count = artist.albumCount, count > 0 {
                    Text(count, format: .number)
                        .font(Theme.Typeface.numeric)
                        .foregroundStyle(Theme.inkFaint)
                        .accessibilityLabel("\(count) albums")
                }
            }
            .frame(minHeight: 60)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .contextMenu { ArtistMenuItems(artist: artist) }
    }
}

struct ArtistMenuItems: View {
    let artist: Artist

    @Environment(AppModel.self) private var model

    var body: some View {
        let isStarred = model.library.starredArtists.contains(artist.id)
        Button("Play", systemImage: "play") { Task { await model.play(artist: artist) } }
        Button("Shuffle", systemImage: "shuffle") { Task { await model.play(artist: artist, shuffled: true) } }
        Button(isStarred ? "Remove from favorites" : "Add to favorites", systemImage: isStarred ? "heart.slash" : "heart") {
            model.library.toggleStar(artist: artist)
        }
        PinButton(pin: Pin(artist))
    }
}

struct ArtistBubble: View {
    let artist: Artist

    var body: some View {
        NavigationLink(value: Route.artist(artist)) {
            VStack(spacing: Theme.Space.small) {
                ArtworkView(id: artist.coverArt, size: .medium, isCircle: true)
                Text(artist.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
            .frame(width: 112)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
    }
}

struct PlaylistRow: View {
    let playlist: Playlist

    @Environment(AppModel.self) private var model
    @Environment(PlaylistEditor.self) private var editor

    var body: some View {
        NavigationLink(value: Route.playlist(playlist)) {
            VStack(spacing: 0) {
                HStack(spacing: Theme.Space.medium) {
                    ArtworkView(id: playlist.coverArt, size: .thumbnail, cornerRadius: 14)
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
                Hairline().padding(.leading, 76)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .contextMenu {
            Button("Play", systemImage: "play") { Task { await model.play(playlist: playlist) } }
            Button("Shuffle", systemImage: "shuffle") { Task { await model.play(playlist: playlist, shuffled: true) } }
            PinButton(pin: Pin(playlist))
            if !model.isOffline {
                Button("Download", systemImage: "arrow.down.circle") { Task { await model.download(playlist: playlist) } }
                Divider()
                Button("Rename", systemImage: "pencil") { editor.rename(playlist) }
                Button("Delete", systemImage: "trash", role: .destructive) { editor.deleting = playlist }
            }
        }
    }
}

// MARK: Nothing to list

struct ListingPlaceholder: View {
    let listing: Listing
    let isReady: Bool

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlaylistEditor.self) private var editor

    var body: some View {
        let library = model.library
        if listing.count == 0 {
            if listing.kind == .songs, let arrived = library.songsArrived {
                SongsProgress(arrived: arrived)
            } else if !isReady || (listing.kind == .songs && library.isReadingSongs) {
                LoadingRow()
            } else if listing.kind == .songs, library.songsFailed {
                ContentUnavailableView {
                    Label("Songs unavailable", systemImage: "wifi.slash")
                } description: {
                    Text("The list of songs did not arrive from the server.")
                } actions: {
                    Button("Retry") { Task { await library.loadSongs() } }
                }
            } else if !listing.filters.isEmpty {
                filtered
            } else if library.isLoadingLibrary || library.isLoadingHome {
                LoadingRow()
            } else {
                empty
            }
        }
    }

    @ViewBuilder private var filtered: some View {
        if listing.filters == [.favorites] {
            ContentUnavailableView("No favorites here", systemImage: "heart", description: Text("Tap the heart on what you like to keep it here."))
        } else if listing.filters == [.downloaded] {
            ContentUnavailableView("Nothing downloaded", systemImage: "arrow.down.circle",
                                   description: Text("Download an album or a playlist to listen without a connection."))
        } else {
            ContentUnavailableView {
                Label("Nothing matches these filters", systemImage: "line.3.horizontal.decrease")
            } actions: {
                Button("Clear filters") { router.clearFilters() }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if model.isOffline {
            ContentUnavailableView("Nothing downloaded", systemImage: "arrow.down.circle",
                                   description: Text("Download albums while you are online to listen here."))
        } else if listing.kind == .playlists {
            ContentUnavailableView {
                Label("No playlists", systemImage: "music.note.list")
            } description: {
                Text("Playlists live on your Navidrome server, so every device sees them.")
            } actions: {
                Button("New playlist") { editor.create() }
            }
        } else {
            ContentUnavailableView("Your library is empty", systemImage: "music.note",
                                   description: Text("Add music to your Navidrome server and it will appear here."))
        }
    }
}

private struct SongsProgress: View {
    let arrived: Int

    @Environment(AppModel.self) private var model

    var body: some View {
        let total = model.library.albums.reduce(0) { $0 + ($1.songCount ?? 0) }
        VStack(spacing: Theme.Space.medium) {
            if total > 0 {
                ProgressView(value: Double(min(arrived, total)), total: Double(total)).frame(maxWidth: 220)
            } else {
                ProgressView()
            }
            Text("Reading your songs. This happens once, then they stay on this device.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .tint(Theme.accent)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.section)
        .padding(.horizontal, Theme.Space.screen)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Downloads

/// What is on the device and what is still arriving. Shown with the Downloaded filter, or when something needs attention.
struct DownloadsStatus: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var confirmsRemoval = false

    var body: some View {
        let downloads = model.downloads
        let isManaging = router.browser.activeFilters.contains(.downloaded) && downloads.index.count > 0
        if isManaging || downloads.activeCount > 0 || !downloads.failed.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if isManaging {
                    HStack {
                        Text("\(downloads.index.count) songs, \(downloads.index.totalBytes.formatted(.byteCount(style: .file)))")
                        Spacer()
                        Button("Remove all", role: .destructive) { confirmsRemoval = true }
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                    }
                }
                if downloads.activeCount > 0 {
                    if model.isWaitingForWiFi {
                        Label("Waiting for Wi-Fi. You can allow mobile data in Settings.", systemImage: "wifi")
                    } else {
                        Label("\(downloads.activeCount) downloads in progress", systemImage: "arrow.down.circle")
                    }
                }
                if !downloads.failed.isEmpty {
                    HStack {
                        Label("\(downloads.failed.count) downloads failed", systemImage: "exclamationmark.circle")
                        Spacer()
                        Button("Retry") { downloads.retryFailed() }
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .buttonStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(Theme.inkSoft)
            .padding(Theme.Space.standard)
            .background(Theme.raised, in: .rect(cornerRadius: Theme.Radius.card))
            .padding(.horizontal, Theme.Space.screen)
            .confirmationDialog("Remove every download?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                Button("Remove all downloads", role: .destructive) { Task { await model.removeAllDownloads() } }
            } message: {
                Text("The music stays on your server.")
            }
        }
    }
}
