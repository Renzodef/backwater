import BackwaterKit
import SwiftUI

@MainActor
@Observable
final class PlaylistEditor {
    var isCreating = false
    var renaming: Playlist?
    var deleting: Playlist?
    var name = ""

    func create() {
        name = ""
        isCreating = true
    }

    func rename(_ playlist: Playlist) {
        name = playlist.name
        renaming = playlist
    }

    fileprivate var cleanName: String? {
        let name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}

struct PlaylistDialogs: ViewModifier {
    @Bindable var editor: PlaylistEditor

    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .alert("New playlist", isPresented: $editor.isCreating) {
                TextField("Name", text: $editor.name)
                Button("Create") {
                    guard let name = editor.cleanName else { return }
                    Task { _ = await model.library.createPlaylist(name: name) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename playlist", isPresented: Binding { editor.renaming != nil } set: { if !$0 { editor.renaming = nil } }) {
                TextField("Name", text: $editor.name)
                Button("Rename") {
                    guard let playlist = editor.renaming, let name = editor.cleanName else { return }
                    Task { _ = await model.library.rename(playlist, to: name) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete this playlist?", isPresented: Binding { editor.deleting != nil } set: { if !$0 { editor.deleting = nil } },
                                titleVisibility: .visible) {
                Button("Delete playlist", role: .destructive) {
                    guard let playlist = editor.deleting else { return }
                    Task { _ = await model.library.delete(playlist) }
                }
            } message: {
                Text("It is removed from your server and from every device.")
            }
    }
}
