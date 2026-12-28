import BackwaterKit
import Foundation
#if os(iOS)
import UIKit
#endif

/// An assistant pauses, skips or stops the music from somewhere else. It cannot see what happens here, so it gets an answer.
extension AppModel {
    /// The system does not let the app begin with music right now.
    struct NoSoundAllowed: Error {}

    func carryOut(_ control: AssistantRequest.Control, as id: String) async throws -> AssistantAnswer {
        switch control {
        case .pause:
            guard let song = player.currentSong else { return AssistantAnswer(id: id, state: .stopped, remark: .empty) }
            player.pause()
            return AssistantAnswer(id: id, state: .paused, song: song.id)
        case .resume, .next, .previous:
            return try await move(control, as: id)
        case .stop:
            endMusic()
            await forgetSharedQueue()
            return AssistantAnswer(id: id, state: .stopped)
        case .close:
            endMusic()
            await forgetSharedQueue()
            // Now that the last sound has faded, or the system would call the session busy.
            AudioSessionBridge.deactivate()
            isClosing = true
            let isOutOfSight = isInBackground && !isCarPlayConnected
            return AssistantAnswer(id: id, state: .closed, remark: mayQuit ? .quits : isOutOfSight ? nil : .visible)
        }
    }

    private func move(_ control: AssistantRequest.Control, as id: String) async throws -> AssistantAnswer {
        guard let before = player.current else { return AssistantAnswer(id: id, state: .stopped, remark: .empty) }
        // As with music that is asked for, the request waits until someone opens the app.
        if !player.isPlaying, !player.hooks.mayStart() { throw NoSoundAllowed() }
        var remark: AssistantAnswer.Remark?
        switch control {
        case .next:
            player.next()
            if player.current?.id == before.id { remark = .last }
        case .previous:
            player.previousSong()
            if player.current?.id == before.id { remark = .first }
        default:
            if !player.intendsToPlay { player.resume() }
        }
        await musicBegins(within: 8)
        if !player.intendsToPlay, remark != .last { remark = .failed }
        return AssistantAnswer(id: id, state: player.isPlaying ? .playing : player.intendsToPlay ? .starting : .paused,
                               song: player.currentSong?.id, remark: remark)
    }

    func musicBegins(within seconds: Int) async {
        for _ in 0..<(seconds * 10) where player.intendsToPlay && !player.isPlaying { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// Ending the app would end its downloads too, and take it away from someone who drives.
    private var mayQuit: Bool { quit != nil && downloads.activeCount == 0 && !isCarPlayConnected }

    /// On an iPhone no app may end itself. Without sound, and with nothing left to do, the system puts it to sleep in the
    /// background. On the screen it goes back to where it starts.
    func finishClosing() {
        isClosing = false
        closings += 1
        if mayQuit { quit?() }
    }

    /// Puts the answer into a bookmark of this device. `bookmarks` is what the server has, and follows the change.
    func leave(_ answer: AssistantAnswer, among bookmarks: inout [SongBookmark]) async {
        guard let client = library.client else { return }
        let former = AssistantAnswers.bookmark(of: preferences.deviceTag, in: bookmarks)
        var answers = AssistantAnswers(device: ThisDevice.kind.lowercased(), tag: preferences.deviceTag, after: former)
        answers.add(answer)
        guard let song = await songForNote(former, among: bookmarks),
              (try? await client.saveBookmark(songID: song, comment: answers.comment)) != nil else { return }
        bookmarks.removeAll { $0.songID == song }
        bookmarks.append(SongBookmark(songID: song, comment: answers.comment))
    }

    /// A song has only one bookmark, and one that is there already is never replaced.
    func songForNote(_ former: SongBookmark?, among bookmarks: [SongBookmark]) async -> String? {
        if let former { return former.songID }
        let taken = Set(bookmarks.map(\.songID))
        return try? await library.client?.randomSongs(count: 100).first { !taken.contains($0.id) }?.id
    }
}

/// Once the music stops the system may put the app to sleep at any moment. This gives it the time to say so first.
@MainActor
final class BackgroundTime {
    #if os(iOS)
    private var task = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
    #else
    init(_ name: String) {}
    func end() {}
    #endif
}
