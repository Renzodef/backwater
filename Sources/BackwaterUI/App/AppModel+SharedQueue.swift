import BackwaterKit
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Music that was playing somewhere else and can go on here.
public struct QueueElsewhere: Equatable, Sendable {
    var songs: [Song]
    var index: Int
    var position: TimeInterval
    var client: String
    var changed: Date
    /// Set when an assistant asked for this music while the app was closed.
    var asked: Asked?

    struct Asked: Equatable, Sendable {
        var isShuffled: Bool
        var playlistID: String?
    }

    var song: Song { songs[index] }

    /// The kind of device for Backwater, or the name of another app.
    var place: String {
        let words = client.split(separator: " ")
        guard words.first == "Backwater", words.count > 2 else { return client }
        return words.dropFirst().dropLast().joined(separator: " ")
    }

    var title: LocalizedStringKey { asked == nil ? "Continue from \(place)" : "Asked by \(place)" }

    var symbol: String {
        if asked != nil { return "sparkles" }
        return switch place {
        case "iPhone": "iphone"
        case "iPad": "ipad"
        case "Mac": "macbook"
        case "Apple Watch": "applewatch"
        default: "music.note.list"
        }
    }
}

@MainActor
enum ThisDevice {
    static var kind: String {
        #if os(iOS)
        if ProcessInfo.processInfo.isiOSAppOnMac { return "Mac" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        return "Mac"
        #endif
    }
}

extension AppModel {
    /// An address has a limited length, so the server gets the songs around the current one.
    private static let sharedHistory = 20
    private static let sharedCount = 150
    /// Older music is not worth asking about.
    private static let sharedAge: TimeInterval = 86_400

    /// Tells the server which device it is, so each one knows its own queue from the others.
    private var queueClient: SubsonicClient? {
        guard let client = library.client else { return nil }
        return SubsonicClient(baseURL: client.baseURL, credentials: client.credentials,
                              clientName: "Backwater \(ThisDevice.kind) \(preferences.deviceTag)")
    }

    /// The queue changed here, or the music was paused. Several changes in a row are sent once.
    func queueChanged() {
        if queueElsewhere != nil { queueElsewhere = nil }
        guard !isPreview else { return }
        hasQueueToShare = true
        shareQueue(after: .seconds(1))
    }

    func shareQueue(after delay: Duration = .zero) {
        guard hasQueueToShare else { return }
        shareTask?.cancel()
        shareTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, !isOffline, let client = queueClient, let current = player.queue.current else { return }
            let queue = player.queue
            let songs = queue.history.suffix(Self.sharedHistory) + [current] + queue.upNext.prefix(Self.sharedCount - Self.sharedHistory)
            hasQueueToShare = false
            do {
                try await client.savePlayQueue(songIDs: songs.map(\.song.id), currentID: current.song.id, position: player.clock.time)
            } catch SubsonicError.unreachable {
                hasQueueToShare = true
            } catch {}
        }
    }

    /// No music, nothing to go on with, and nothing that was offered.
    func endMusic() {
        player.stop()
        shareTask?.cancel()
        hasQueueToShare = false
        queueElsewhere = nil
        songsAhead.removeAll()
        player.glance.clear()
    }

    /// The other devices need not go on with music that was stopped here. What one of them left is none of this one's business.
    func forgetSharedQueue() async {
        guard let client = queueClient, let saved = try? await client.playQueue(), saved.changedBy == client.clientName else { return }
        try? await client.clearPlayQueue()
    }

    /// Looks for music that was left on another device. Nothing is offered while something plays here.
    func lookForQueueElsewhere() async {
        guard phase == .ready, !isPreview, !isOffline, !player.intendsToPlay, !hasQueueToShare, let client = queueClient,
              Date().timeIntervalSince(lastQueueCheck) > 30 else { return }
        lastQueueCheck = Date()
        guard let saved = try? await client.playQueue(), !player.intendsToPlay, !hasQueueToShare, queueElsewhere?.asked == nil else { return }
        queueElsewhere = offer(saved, ownClient: client.clientName)
    }

    private func offer(_ saved: SavedQueue, ownClient: String) -> QueueElsewhere? {
        guard let client = saved.changedBy, client != ownClient, let changed = saved.changed,
              changed > preferences.dismissedQueue ?? .distantPast, Date().timeIntervalSince(changed) < Self.sharedAge,
              let index = saved.songs.firstIndex(where: { $0.id == saved.currentID }) ?? saved.songs.indices.first else { return nil }
        return QueueElsewhere(songs: saved.songs, index: index, position: saved.position, client: client, changed: changed)
    }

    func continueFromElsewhere() {
        guard let offer = queueElsewhere else { return }
        queueElsewhere = nil
        if let asked = offer.asked {
            player.play(offer.songs, shuffled: asked.isShuffled, playlistID: asked.playlistID)
            return
        }
        preferences.dismissedQueue = offer.changed
        player.play(offer.songs, startAt: offer.index, at: offer.position)
    }

    func dismissQueueElsewhere() {
        if queueElsewhere?.asked == nil { preferences.dismissedQueue = queueElsewhere?.changed }
        queueElsewhere = nil
    }
}
