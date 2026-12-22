import BackwaterKit
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                LargeHeading("Library", eyebrow: model.isOffline ? "Offline" : nil)
                VStack(spacing: 0) {
                    ForEach(LibrarySection.allCases, id: \.self) { section in
                        NavigationLink(value: Route.section(section)) {
                            IndexRow(title: section.title, count: count(for: section))
                        }
                        .buttonStyle(PressableStyle(scale: 0.99))
                        Hairline()
                    }
                }
                .padding(.horizontal, Theme.Space.screen)
                if !model.isOffline {
                    AlbumShelf(title: "Recently added", albums: model.library.recentlyAdded, shelf: .recentlyAdded)
                }
            }
        }
        .refreshable {
            await model.refreshConnection()
            await model.library.refreshLibrary()
        }
        .screenTitle("Library")
    }

    private func count(for section: LibrarySection) -> Int? {
        switch section {
        case .artists: model.visibleArtists.count
        case .albums: model.visibleAlbums.count
        case .playlists: model.isOffline ? model.downloads.index.pinnedPlaylists.count : model.library.playlists.count
        case .favorites: model.library.starred.songs.count + model.library.starred.albums.count + model.library.starred.artists.count
        case .downloads: model.downloads.index.count
        }
    }
}

private struct IndexRow: View {
    let title: LocalizedStringKey
    let count: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.Typeface.title)
                .foregroundStyle(Theme.ink)
            Spacer()
            if let count, count > 0 {
                Text(count, format: .number)
                    .font(Theme.Typeface.numeric)
                    .foregroundStyle(Theme.inkFaint)
            }
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.inkFaint)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 60)
        .contentShape(.rect)
    }
}

struct SortMenu<Key: Hashable & CaseIterable & Codable & Sendable>: View where Key.AllCases: RandomAccessCollection {
    @Binding var choice: SortChoice<Key>
    let title: (Key) -> LocalizedStringKey
    let defaultAscending: (Key) -> Bool

    var body: some View {
        Menu {
            Picker("Sort by", selection: Binding(get: { choice.key }, set: { choice = SortChoice(key: $0, ascending: defaultAscending($0)) })) {
                ForEach(Array(Key.allCases), id: \.self) { key in
                    Text(title(key)).tag(key)
                }
            }
            .pickerStyle(.inline)
            Picker("Order", selection: $choice.ascending) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            }
            .pickerStyle(.inline)
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .buttonStyle(IconButtonStyle())
        .menuIndicator(.hidden)
    }
}

extension AlbumSortKey {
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
        case .title: "Title"
        case .artist: "Artist"
        case .album: "Album"
        case .duration: "Duration"
        case .dateAdded: "Date added"
        case .playCount: "Play count"
        }
    }
}

struct AlbumsView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""

    init() {}

    private var albums: [Album] {
        let sorted = model.visibleAlbums.sorted(by: model.preferences.albumSort)
        let needle = filter.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.localizedStandardContains(needle) || ($0.artist ?? "").localizedStandardContains(needle)
        }
    }

    var body: some View {
        @Bindable var preferences = model.preferences
        let albums = albums
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading("Albums") {
                    SortMenu(choice: $preferences.albumSort, title: \.title, defaultAscending: \.defaultAscending)
                    Button(preferences.albumsAsList ? "Show as grid" : "Show as list",
                           systemImage: preferences.albumsAsList ? "square.grid.2x2" : "list.bullet") {
                        withAnimation(Theme.Motion.settle) { preferences.albumsAsList.toggle() }
                    }
                    .buttonStyle(IconButtonStyle())
                }
                InlineSearchField("Filter albums", text: $filter, font: .body)
                if albums.isEmpty {
                    if model.library.isLoadingLibrary {
                        LoadingRow()
                    } else if !filter.isEmpty {
                        ContentUnavailableView.search(text: filter)
                    } else {
                        ContentUnavailableView("No albums", systemImage: "square.stack",
                                               description: Text(model.isOffline ? "Nothing downloaded yet." : "Your server has no albums yet."))
                    }
                } else if preferences.albumsAsList {
                    LazyVStack(spacing: 0) {
                        ForEach(albums) { album in
                            AlbumListRow(album: album)
                            Hairline().padding(.leading, 72)
                        }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                } else {
                    AlbumGrid(albums: albums)
                }
            }
        }
        .refreshable { await model.library.refreshLibrary() }
        .screenTitle("Albums")
    }
}

struct AlbumListRow: View {
    let album: Album

    var body: some View {
        NavigationLink(value: Route.album(album)) {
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
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .contextMenu { AlbumMenuItems(album: album) }
    }
}

struct ArtistsView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""

    init() {}

    private var sections: [(title: String, artists: [Artist])] {
        var artists = model.visibleArtists.sorted(by: model.preferences.artistSort)
        let needle = filter.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty { artists = artists.filter { $0.name.localizedStandardContains(needle) } }
        guard model.preferences.artistSort.key == .name else { return artists.isEmpty ? [] : [("", artists)] }
        var result: [(title: String, artists: [Artist])] = []
        for artist in artists {
            let title = LibrarySort.sectionTitle(artist.sortName ?? artist.name)
            if let existing = result.firstIndex(where: { $0.title == title }) {
                result[existing].artists.append(artist)
            } else {
                result.append((title, [artist]))
            }
        }
        return result
    }

    var body: some View {
        @Bindable var preferences = model.preferences
        let sections = sections
        ScreenScroll {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                LargeHeading("Artists") {
                    SortMenu(choice: $preferences.artistSort, title: \.title, defaultAscending: \.defaultAscending)
                }
                .padding(.bottom, Theme.Space.large)
                InlineSearchField("Filter artists", text: $filter, font: .body)
                if sections.isEmpty {
                    if model.library.isLoadingLibrary {
                        LoadingRow()
                    } else if !filter.isEmpty {
                        ContentUnavailableView.search(text: filter)
                    } else {
                        ContentUnavailableView("No artists", systemImage: "music.microphone",
                                               description: Text(model.isOffline ? "Nothing downloaded yet." : "Your server has no artists yet."))
                    }
                }
                ForEach(sections, id: \.title) { section in
                    if !section.title.isEmpty {
                        Text(verbatim: section.title)
                            .font(Theme.Typeface.heading)
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, Theme.Space.screen)
                            .padding(.top, Theme.Space.large)
                            .padding(.bottom, Theme.Space.tight)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.artists) { artist in
                        ArtistRow(artist: artist)
                            .padding(.horizontal, Theme.Space.screen)
                    }
                }
            }
        }
        .refreshable { await model.library.refreshLibrary() }
        .screenTitle("Artists")
    }
}

struct ArtistRow: View {
    let artist: Artist

    @Environment(AppModel.self) private var model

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
        .contextMenu {
            Button("Play", systemImage: "play") { Task { await model.play(artist: artist) } }
            Button("Shuffle", systemImage: "shuffle") { Task { await model.play(artist: artist, shuffled: true) } }
            Button(model.library.starredArtists.contains(artist.id) ? "Remove from favorites" : "Add to favorites",
                   systemImage: model.library.starredArtists.contains(artist.id) ? "heart.slash" : "heart") {
                model.library.toggleStar(artist: artist)
            }
        }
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
