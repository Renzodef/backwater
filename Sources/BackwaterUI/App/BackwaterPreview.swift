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

    public static func liveModel() -> AppModel {
        AppModel(paths: .temporary(), secrets: MemorySecretStore(),
                 defaults: UserDefaults(suiteName: "backwater.live.\(UUID().uuidString)") ?? .standard,
                 backgroundDownloads: false)
    }
}
