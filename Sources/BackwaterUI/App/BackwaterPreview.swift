import Foundation
import BackwaterKit

@MainActor
public enum BackwaterPreview {
    public static var albums: [Album] { DemoLibrary.albums }
    public static var artists: [Artist] { DemoLibrary.artists }
    public static var playlists: [Playlist] { DemoLibrary.playlists }

    public static func songs(of album: Album) -> [Song] { DemoLibrary.songs(for: album) }

    /// Music that was left on another device.
    public static func leaveQueue(for model: AppModel) {
        model.queueElsewhere = QueueElsewhere(songs: DemoLibrary.songs(for: albums[4]), index: 1, position: 62, client: "Backwater iPhone 0000", changed: Date())
    }

    /// The songs of an album as if a playlist had them, waiting to be played.
    public static func queuePlaylist(for model: AppModel) {
        var queue = PlayQueue()
        queue.replace(with: DemoLibrary.songs(for: albums[2]), startAt: 1, playlistID: playlists[0].id)
        model.player.stop()
        model.player.restore(PlayerSnapshot(queue: queue, position: 74))
    }

    public static func signedOutModel() -> AppModel {
        AppModel.preview(playing: false, signedOut: true)
    }

    /// A library of believable size, on a server with or without a play history.
    public static func furnish(_ model: AppModel, hasHistory: Bool) {
        model.library.albums = (DemoLibrary.albums + DemoLibrary.archive).map { album in
            guard !hasHistory else { return album }
            var album = album
            (album.playCount, album.played) = (nil, nil)
            return album
        }
        if !hasHistory { (model.library.recentlyPlayed, model.library.mostPlayed) = ([], []) }
    }

    public static func liveModel() -> AppModel {
        AppModel(paths: .temporary(), secrets: MemorySecretStore(),
                 defaults: UserDefaults(suiteName: "backwater.live.\(UUID().uuidString)") ?? .standard,
                 backgroundDownloads: false)
    }
}
