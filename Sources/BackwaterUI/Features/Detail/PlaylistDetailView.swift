import BackwaterKit
import SwiftUI

struct PlaylistDetailView: View {
    private struct Entry: Identifiable, Hashable {
        var id = UUID()
        let song: Song
    }

    let playlist: Playlist

    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutMode) private var layoutMode
    @State private var entries: [Entry] = []
    @State private var name: String
    @State private var isLoaded = false
    @State private var didFail = false
    @State private var confirmsDownload = false
    @State private var selection = Selection(.songs([]))
    #if os(iOS)
    @State private var editMode = EditMode.inactive
    #endif

    init(playlist: Playlist) {
        self.playlist = playlist
        name = playlist.name
    }

    private var downloadCount: DownloadCount {
        entries.isEmpty ? model.downloadCount(of: playlist) : model.downloadCount(ofPlaylistWith: songs)
    }

    /// As the server has them. A line is removed by its place there, whatever the order on the screen.
    private var songs: [Song] { entries.map(\.song) }
    private var order: SortChoice<SongSortKey> { model.preferences.order(of: playlist) }
    /// Hearts can be taken away offline too. Their order is the one in which they were given.
    private var canRemove: Bool { playlist.isFavorites || !model.isOffline }
    private var canReorder: Bool { !playlist.isFavorites && !model.isOffline && !entries.isEmpty }
    private var canMove: Bool { canReorder && order == playlist.ownOrder }

    var body: some View {
        let shown = LibrarySort.songs(entries, by: order, song: \.song)
        List {
            header(shown.map(\.song))
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if entries.isEmpty {
                placeholder
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(shown) { entry in
                SongRow(song: entry.song) { model.play(songs: shown.map(\.song), startAt: entry.song, from: playlist) }
                    .listRowInsets(EdgeInsets(top: 2, leading: Theme.Space.screen, bottom: 2, trailing: Theme.Space.medium))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Theme.hairline.color(for: colorScheme))
                    // A list with other swipes no longer adds this one by itself.
                    .swipeActions(edge: .trailing) {
                        if canRemove {
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                delete([entry])
                            }
                        }
                    }
            }
            .onMove(perform: canMove ? move : nil)
            .onDelete(perform: canRemove ? { offsets in delete(offsets.map { shown[$0] }) } : nil)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .environment(selection)
        .onChange(of: shown, initial: true) { selection.offer(.songs($1.map(\.song))) }
        .onChange(of: canRemove && !playlist.isFavorites, initial: true) { _, canTakeOut in
            // Favorites have their heart for that.
            selection.takeOut = canTakeOut ? { songs in
                let ids = Set(songs.map(\.id))
                delete(entries.filter { ids.contains($0.song.id) })
            } : nil
        }
        .screenTitle(verbatim: name)
        .refreshable {
            if playlist.isFavorites { await model.library.refreshStarred() } else { await load() }
        }
        .task(id: playlist.id) { await load() }
        .onChange(of: playlist.isFavorites ? model.library.starred.songs : []) { _, songs in
            if playlist.isFavorites { withAnimation(Theme.Motion.settle) { show(songs) } }
        }
        #if os(iOS)
        .environment(\.editMode, $editMode)
        #endif
    }

    private func load() async {
        do {
            let detail = try await model.library.playlistDetail(id: playlist.id)
            show(detail.songs)
            name = detail.playlist.name
            didFail = false
        } catch {
            didFail = entries.isEmpty
        }
        isLoaded = true
    }

    /// Lines that stay keep their identity, so only the change is animated.
    private func show(_ songs: [Song]) {
        guard playlist.isFavorites else {
            entries = songs.map { Entry(song: $0) }
            return
        }
        let known = Dictionary(entries.map { ($0.song.id, $0.id) }) { first, _ in first }
        entries = songs.map { Entry(id: known[$0.id] ?? UUID(), song: $0) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
        let ordered = songs
        Task {
            if await !model.library.reorder(playlist, songs: ordered) { await load() }
        }
    }

    private func delete(_ removed: [Entry]) {
        if playlist.isFavorites {
            for song in removed.map(\.song) where model.library.starredSongs.contains(song.id) { model.library.toggleStar(song: song) }
            return
        }
        let offsets = IndexSet(removed.compactMap { entries.firstIndex(of: $0) })
        entries.remove(atOffsets: offsets)
        Task {
            if await !model.library.removeSongs(at: Array(offsets), from: playlist) { await load() }
        }
    }

    private func header(_ shown: [Song]) -> some View {
        let side: CGFloat = layoutMode == .compact ? 120 : 180
        return VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack(alignment: .bottom, spacing: Theme.Space.standard) {
                ArtworkView(id: playlist.coverArt, size: .medium, cornerRadius: Theme.Radius.hero)
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Eyebrow("Playlist")
                    Text(verbatim: name)
                        .font(Theme.Typeface.title)
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: Meta.line(songs: entries.isEmpty ? playlist.songCount : entries.count,
                                             seconds: entries.isEmpty ? playlist.duration : songs.reduce(0) { $0 + ($1.duration ?? 0) }))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.inkSoft)
                    DownloadSummary(count: downloadCount, isFavorites: playlist.isFavorites)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Theme.Space.medium) {
                Button("Play", systemImage: "play.fill") { model.play(songs: shown, from: playlist) }
                    .buttonStyle(CapsuleActionStyle(.filled))
                Button("Shuffle", systemImage: "shuffle") { model.play(songs: shown, shuffled: true, from: playlist) }
                    .buttonStyle(CapsuleActionStyle(.outlined))
            }
            .frame(maxWidth: 520)
            .disabled(model.playable(songs).isEmpty)
            HStack(spacing: Theme.Space.small) {
                if entries.count > 1 { orderLine }
                Spacer(minLength: 0)
                SelectButton(selection: selection)
                downloadControl
            }
            .frame(maxWidth: 520)
        }
        .padding(.horizontal, Theme.Space.screen)
        .padding(.top, Theme.Space.standard)
        .padding(.bottom, entries.count > 1 ? Theme.Space.tight : Theme.Space.large)
    }

    /// Says how the songs are sorted and changes it. While they are moved by hand it only ends that.
    @ViewBuilder private var orderLine: some View {
        #if os(iOS)
        if editMode == .active {
            Button { withAnimation { editMode = .inactive } } label: { orderLabel("Done", symbol: "checkmark") }
                .buttonStyle(PressableStyle())
                .foregroundStyle(Theme.accent)
        } else {
            orderMenu
        }
        #else
        orderMenu
        #endif
    }

    private var orderMenu: some View {
        Menu {
            SortPickers(keys: playlist.sortKeys, choice: Binding { order } set: { choice in
                withAnimation(Theme.Motion.settle) { model.preferences.setOrder(choice, of: playlist) }
            }, title: \.title, defaultAscending: \.defaultAscending)
            #if os(iOS)
            if canReorder {
                Button("Move songs", systemImage: "line.3.horizontal") {
                    model.preferences.setOrder(playlist.ownOrder, of: playlist)
                    withAnimation { editMode = .active }
                }
            }
            #endif
        } label: {
            orderLabel(order.title, symbol: "arrow.up.arrow.down")
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .foregroundStyle(Theme.inkSoft)
        .accessibilityHint("Order of the songs")
    }

    private func orderLabel(_ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
            Text(title)
        }
        .font(.subheadline)
        .frame(minHeight: 40)
        .contentShape(.rect)
    }

    @ViewBuilder private var downloadControl: some View {
        if let progress = model.downloads.albumProgress(songs) {
            ProgressRing(value: progress)
                .frame(width: 22, height: 22)
                .frame(width: 48, height: 48)
                .accessibilityLabel("Downloading")
        } else if downloadCount.songs == 0 || !model.isOffline && !(model.isDownloaded(playlist) && model.downloads.isComplete(songs)) {
            Button("Download", systemImage: "arrow.down.circle") {
                if playlist.isFavorites { confirmsDownload = true } else { Task { await model.download(playlist: playlist) } }
            }
            .buttonStyle(IconButtonStyle(size: 48))
            .font(.title3)
            .foregroundStyle(Theme.inkSoft)
            .disabled(model.isOffline || songs.isEmpty)
            .modifier(FavoritesDownloadDialog(isPresented: $confirmsDownload))
        }
        if downloadCount.songs > 0 {
            Button("Remove downloads", systemImage: "trash") {
                model.askToRemoveDownloads(of: PlaylistDetail(playlist: playlist, songs: songs))
            }
            .buttonStyle(IconButtonStyle(size: 48))
            .font(.title3)
            .foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder private var placeholder: some View {
        if !isLoaded {
            LoadingRow()
        } else if didFail {
            ContentUnavailableView("Playlist unavailable", systemImage: "wifi.slash",
                                   description: Text("Connect to your server to load this playlist."))
        } else if playlist.isFavorites {
            ContentUnavailableView("No favorites yet", systemImage: "heart", description: Text("Tap the heart on a song and it appears here."))
        } else {
            ContentUnavailableView("No songs yet", systemImage: "music.note.list",
                                   description: Text("Use “Add to playlist” on any song or album."))
        }
    }
}

/// Asked wherever favorites can be downloaded, because from then on every heart also downloads.
struct FavoritesDownloadDialog: ViewModifier {
    @Binding var isPresented: Bool

    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog("Download your favorites?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Download") { model.setDownloadsFavorites(true) }
        } message: {
            // The body is asked for again when the question comes up. Only then does the answer matter.
            if isPresented { size }
        }
    }

    private var size: Text {
        let songs = model.library.starred.songs
        let count = Text("Favorite songs: \(songs.count).")
        if let shortage = model.downloads.shortage(for: songs) {
            return Text("\(count) \(Text(verbatim: shortage.text)) \(Text("What does not fit waits until there is room."))")
        }
        let bytes = model.downloads.size(of: songs)
        return bytes > 0 ? Text("\(count) \(Text("They take about \(bytes.inBytes)."))") : count
    }
}
