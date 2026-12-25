import BackwaterKit
import SwiftUI

struct PlaylistPickerSheet: View {
    let songs: [Song]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var isWorking = false

    init(songs: [Song]) {
        self.songs = songs
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New playlist", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(create)
                        Button("Create", action: create)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
                    }
                } footer: {
                    Text("\(songs.count) songs will be added.")
                }
                Section {
                    ForEach([model.library.favorites] + model.library.playlists.sorted(by: model.preferences.playlistSort)) { playlist in
                        Button {
                            add(to: playlist)
                        } label: {
                            HStack(spacing: Theme.Space.medium) {
                                ArtworkView(id: playlist.coverArt, size: .thumbnail, cornerRadius: 4)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: playlist.name)
                                        .foregroundStyle(Theme.ink)
                                    Text("\(playlist.songCount ?? 0) songs")
                                        .font(.footnote)
                                        .foregroundStyle(Theme.inkSoft)
                                }
                                Spacer()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                    }
                }
            }
            .navigationTitle("Add to playlist")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            if await model.library.createPlaylist(name: name, songs: songs) { dismiss() }
            isWorking = false
        }
    }

    private func add(to playlist: Playlist) {
        isWorking = true
        Task {
            if await model.library.add(songs, to: playlist) { dismiss() }
            isWorking = false
        }
    }
}
