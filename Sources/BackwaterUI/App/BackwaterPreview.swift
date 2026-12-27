import Foundation
import SwiftUI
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

    /// Lyrics from a server that knows the time of every word.
    public static func timeWords(for model: AppModel) {
        model.player.hooks.lyrics = { _ in .just(DemoLibrary.timedLyrics) }
        let snapshot = PlayerSnapshot(queue: model.player.queue, position: 46.2)
        model.player.stop()
        model.player.restore(snapshot)
    }

    /// A queue that similar music follows.
    public static func suggestMusic(for model: AppModel) {
        var queue = PlayQueue()
        queue.replace(with: Array(DemoLibrary.songs(for: albums[0]).prefix(4)), startAt: 1)
        queue.suggest(similar)
        show(queue, on: model)
    }

    public static func startRadio(for model: AppModel) {
        var queue = PlayQueue()
        queue.startRadio(with: DemoLibrary.songs(for: albums[0])[1], like: albums[0].id)
        queue.suggest(similar)
        show(queue, on: model)
    }

    /// Signed in to two servers, the first one behind a gate.
    public static func addServer(to model: AppModel) {
        guard let profile = model.profile else { return }
        model.servers = [profile, ServerProfile(remoteURL: URL(string: "https://records.example.net"), localURL: nil, username: "guest")]
        let headers = [ServerHeader(name: "CF-Access-Client-Id", value: "preview"), ServerHeader(name: "CF-Access-Client-Secret", value: "preview")]
        if let data = try? JSONEncoder().encode(headers) { model.secrets.write(data, account: profile.id.uuidString + ".headers") }
    }

    public static var onboardingForAnotherServer: some View { OnboardingView(isAdding: true) }

    private static var similar: [Song] { albums[2...].prefix(9).compactMap { DemoLibrary.songs(for: $0).last } }

    private static func show(_ queue: PlayQueue, on model: AppModel) {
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
