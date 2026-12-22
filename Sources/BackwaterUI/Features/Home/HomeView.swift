import BackwaterKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.layoutMode) private var layoutMode

    var body: some View {
        let library = model.library
        ScreenScroll {
            content
                .background(alignment: .top) {
                    if !model.isOffline {
                        TintedBackdrop(artworkID: library.recentlyAdded.first?.coverArt)
                    }
                }
        }
        .refreshable {
            await model.refreshConnection()
            await model.library.refreshHome()
        }
        .screenTitle("Home")
    }

    private var content: some View {
        let library = model.library
        return VStack(alignment: .leading, spacing: Theme.Space.section) {
            header
            if model.isOffline {
                OfflineNote()
                AlbumShelf(title: "Downloads", albums: model.downloads.index.albums)
                if model.downloads.index.albums.isEmpty {
                    ContentUnavailableView("Nothing downloaded", systemImage: "arrow.down.circle",
                                           description: Text("Download albums while you are online to listen here."))
                }
            } else if library.recentlyAdded.isEmpty, library.isLoadingHome || !library.hasLoadedHome {
                LoadingRow()
            } else if library.recentlyAdded.isEmpty {
                ContentUnavailableView("Your library is empty", systemImage: "music.note",
                                       description: Text("Add music to your Navidrome server and it will appear here."))
            } else {
                if let latest = library.recentlyAdded.first {
                    FeatureCard(album: latest)
                }
                AlbumShelf(title: "Jump back in", albums: library.recentlyPlayed, shelf: .recentlyPlayed)
                AlbumShelf(title: "Recently added", albums: Array(library.recentlyAdded.dropFirst()), shelf: .recentlyAdded)
                AlbumShelf(title: "Most played", albums: library.mostPlayed, shelf: .mostPlayed)
                AlbumShelf(title: "Discover", albums: library.discover, shelf: .discover)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(Theme.Typeface.eyebrow)
                    .textCase(.uppercase)
                    .tracking(1.4)
                    .foregroundStyle(Theme.inkSoft)
                Text(greeting)
                    .font(Theme.Typeface.display)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if layoutMode == .compact {
                Button("Settings", systemImage: "gearshape") { router.isSettingsPresented = true }
                    .buttonStyle(IconButtonStyle())
                    .font(.title3)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .padding(.horizontal, Theme.Space.screen)
        .padding(.top, Theme.Space.small)
    }

    private var greeting: LocalizedStringKey {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}

struct OfflineNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Theme.Space.medium) {
            Image(systemName: model.preferences.offlineMode ? "airplane" : "wifi.slash")
                .foregroundStyle(Theme.inkSoft)
            Text(model.preferences.offlineMode ? "Offline mode is on. Showing downloads only." : "Server unreachable. Showing downloads only.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.standard)
        .background(Theme.raised, in: .rect(cornerRadius: Theme.Radius.card))
        .padding(.horizontal, Theme.Space.screen)
        .accessibilityElement(children: .combine)
    }
}

struct FeatureCard: View {
    let album: Album

    @Environment(AppModel.self) private var model
    @Environment(\.layoutMode) private var layoutMode

    var body: some View {
        Group {
            if layoutMode == .compact {
                VStack(alignment: .leading, spacing: Theme.Space.standard) {
                    cover
                    HStack(alignment: .top, spacing: Theme.Space.standard) {
                        caption
                        Spacer(minLength: 0)
                        playButton
                    }
                }
            } else {
                HStack(alignment: .bottom, spacing: Theme.Space.large) {
                    cover.frame(width: 260)
                    VStack(alignment: .leading, spacing: Theme.Space.large) {
                        caption
                        playButton
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, Theme.Space.screen)
    }

    private var cover: some View {
        NavigationLink(value: Route.album(album)) {
            ArtworkView(id: album.coverArt, size: .large, cornerRadius: Theme.Radius.hero)
                .shadow(color: .black.opacity(0.18), radius: 22, y: 14)
        }
        .buttonStyle(PressableStyle(scale: 0.985))
        .contextMenu { AlbumMenuItems(album: album) }
        .accessibilityLabel(Text(verbatim: album.name))
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            Eyebrow("Latest arrival")
            Text(album.name)
                .font(layoutMode == .compact ? Theme.Typeface.title : Theme.Typeface.display)
                .foregroundStyle(Theme.ink)
                .lineLimit(3)
            Text(album.artist ?? "")
                .font(.body)
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var playButton: some View {
        Button {
            Task { await model.play(album: album) }
        } label: {
            Image(systemName: "play.fill")
                .font(.title3)
                .foregroundStyle(Theme.background)
                .frame(width: 56, height: 56)
                .background(Theme.ink, in: .circle)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .accessibilityLabel("Play")
    }
}

struct ShelfView: View {
    let shelf: Shelf

    @Environment(AppModel.self) private var model

    private var albums: [Album] {
        switch shelf {
        case .recentlyAdded: model.library.recentlyAdded
        case .recentlyPlayed: model.library.recentlyPlayed
        case .mostPlayed: model.library.mostPlayed
        case .discover: model.library.discover
        }
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading(shelf.title)
                AlbumGrid(albums: albums)
            }
        }
        .screenTitle(shelf.title)
    }
}
