import BackwaterKit
import SwiftUI

struct PlaylistDetailView: View {
    private struct Entry: Identifiable, Hashable {
        let id = UUID()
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
    #if os(iOS)
    @State private var editMode = EditMode.inactive
    #endif

    init(playlist: Playlist) {
        self.playlist = playlist
        name = playlist.name
    }

    private var songs: [Song] { entries.map(\.song) }
    private var canEdit: Bool { !model.isOffline }

    var body: some View {
        List {
            header
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if entries.isEmpty {
                placeholder
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(entries) { entry in
                SongRow(song: entry.song) { model.play(songs: songs, startAt: entry.song) }
                    .listRowInsets(EdgeInsets(top: 2, leading: Theme.Space.screen, bottom: 2, trailing: Theme.Space.medium))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Theme.hairline.color(for: colorScheme))
            }
            .onMove(perform: canEdit ? move : nil)
            .onDelete(perform: canEdit ? delete : nil)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .screenTitle(verbatim: name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { PinButton(pin: Pin(playlist), showsState: true) }
        }
        .refreshable { await load() }
        .task(id: playlist.id) { await load() }
        #if os(iOS)
        .environment(\.editMode, $editMode)
        #endif
    }

    private func load() async {
        do {
            let detail = try await model.library.playlistDetail(id: playlist.id)
            entries = detail.songs.map { Entry(song: $0) }
            name = detail.playlist.name
            didFail = false
        } catch {
            didFail = entries.isEmpty
        }
        isLoaded = true
    }

    private func move(from source: IndexSet, to destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
        let ordered = songs
        Task {
            if await !model.library.reorder(playlist, songs: ordered) { await load() }
        }
    }

    private func delete(at offsets: IndexSet) {
        entries.remove(atOffsets: offsets)
        Task {
            if await !model.library.removeSongs(at: Array(offsets), from: playlist) { await load() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack(alignment: .bottom, spacing: Theme.Space.standard) {
                ArtworkView(id: playlist.coverArt, size: .medium, cornerRadius: Theme.Radius.hero)
                    .frame(width: layoutMode == .compact ? 120 : 180)
                    .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Eyebrow("Playlist")
                    Text(verbatim: name)
                        .font(Theme.Typeface.title)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(3)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: Meta.line(songs: entries.isEmpty ? playlist.songCount : entries.count,
                                             seconds: entries.isEmpty ? playlist.duration : songs.reduce(0) { $0 + ($1.duration ?? 0) }))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Theme.Space.medium) {
                Button("Play", systemImage: "play.fill") { model.play(songs: songs) }
                    .buttonStyle(CapsuleActionStyle(.filled))
                Button("Shuffle", systemImage: "shuffle") { model.play(songs: songs, shuffled: true) }
                    .buttonStyle(CapsuleActionStyle(.outlined))
                downloadControl
                #if os(iOS)
                if canEdit, !entries.isEmpty {
                    Button(editMode == .active ? "Done" : "Edit", systemImage: editMode == .active ? "checkmark" : "arrow.up.arrow.down") {
                        withAnimation { editMode = editMode == .active ? .inactive : .active }
                    }
                    .buttonStyle(IconButtonStyle(size: 48))
                    .font(.title3)
                    .foregroundStyle(editMode == .active ? Theme.accent : Theme.inkSoft)
                }
                #endif
            }
            .frame(maxWidth: 520)
            .disabled(model.playable(songs).isEmpty)
        }
        .padding(.horizontal, Theme.Space.screen)
        .padding(.top, Theme.Space.standard)
        .padding(.bottom, Theme.Space.large)
    }

    @ViewBuilder private var downloadControl: some View {
        if let progress = model.downloads.albumProgress(songs) {
            ProgressRing(value: progress)
                .frame(width: 22, height: 22)
                .frame(width: 48, height: 48)
                .accessibilityLabel("Downloading")
        } else if model.downloads.isDownloaded(playlist: playlist), model.downloads.isComplete(songs) {
            Button("Remove download", systemImage: "arrow.down.circle.fill") {
                model.downloads.remove(playlist: PlaylistDetail(playlist: playlist, songs: songs))
            }
            .buttonStyle(IconButtonStyle(size: 48))
            .font(.title3)
            .foregroundStyle(Theme.accent)
        } else {
            Button("Download", systemImage: "arrow.down.circle") { Task { await model.download(playlist: playlist) } }
                .buttonStyle(IconButtonStyle(size: 48))
                .font(.title3)
                .foregroundStyle(Theme.inkSoft)
                .disabled(model.isOffline)
        }
    }

    @ViewBuilder private var placeholder: some View {
        if !isLoaded {
            LoadingRow()
        } else if didFail {
            ContentUnavailableView("Playlist unavailable", systemImage: "wifi.slash",
                                   description: Text("Connect to your server to load this playlist."))
        } else {
            ContentUnavailableView("No songs yet", systemImage: "music.note.list",
                                   description: Text("Use “Add to playlist” on any song or album."))
        }
    }
}
