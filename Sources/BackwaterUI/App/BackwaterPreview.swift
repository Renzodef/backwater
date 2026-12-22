import Foundation
import BackwaterKit

@MainActor
public enum BackwaterPreview {
    public static var albums: [Album] { DemoLibrary.albums }
    public static var artists: [Artist] { DemoLibrary.artists }
    public static var playlists: [Playlist] { DemoLibrary.playlists }

    public static func signedOutModel() -> AppModel {
        AppModel.preview(playing: false, signedOut: true)
    }

    /// A library of believable size, with a few things pinned.
    public static func furnish(_ model: AppModel) {
        model.library.albums = DemoLibrary.albums + DemoLibrary.archive
        for pin in [Pin(DemoLibrary.playlists[0]), Pin(DemoLibrary.artists[2]), Pin(DemoLibrary.albums.first { $0.id == "album-1-0" } ?? DemoLibrary.albums[0]), Pin(DemoLibrary.playlists[2])] {
            model.preferences.home.toggle(pin)
        }
    }

    public static func liveModel() -> AppModel {
        AppModel(paths: .temporary(), secrets: MemorySecretStore(),
                 defaults: UserDefaults(suiteName: "backwater.live.\(UUID().uuidString)") ?? .standard,
                 backgroundDownloads: false)
    }
}
