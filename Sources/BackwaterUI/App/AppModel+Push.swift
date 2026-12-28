import BackwaterKit
import Foundation
#if os(iOS)
import UIKit
import UserNotifications
#endif

/// A notification can wake the closed app to do what an assistant asked. The server in the folder `mcp` sends it, once it
/// knows the token of this device. Only a server that wants to send any gets the token, and nobody else is asked for permission.
extension AppModel {
    /// Called for every look at the server, so a token that is new or could not be written before gets there too.
    func offerPush(_ style: AssistantBox.PushStyle, among bookmarks: [SongBookmark]) async {
        guard push.environment != nil else { return }
        guard push.token != nil else { return push.register() }
        if style == .alert, !isInBackground { push.askForAlerts() }
        await sharePushAddress(among: bookmarks)
    }

    /// The system gives the token after each start, and another one when it has changed.
    public func pushTokenArrived(_ token: Data) {
        push.token = token
        Task {
            // The look that asked for the token may still be going on.
            while isReadingRequests { try? await Task.sleep(for: .milliseconds(100)) }
            await readRequests(isLooking: true)
        }
    }

    private func sharePushAddress(among bookmarks: [SongBookmark]) async {
        guard let token = push.token, let environment = push.environment, let client = library.client else { return }
        let address = PushAddress(device: ThisDevice.kind.lowercased(), tag: preferences.deviceTag, token: token, environment: environment)
        let former = PushAddress.bookmark(of: address.tag, in: bookmarks)
        guard former?.comment != address.comment else { return }
        // A song has only one bookmark, and one that is there already is never replaced.
        let taken = Set(bookmarks.map(\.songID))
        var song = former?.songID
        if song == nil { song = try? await client.randomSongs(count: 100).first { !taken.contains($0.id) }?.id }
        guard let song else { return }
        // A gate in front of the public address may not let this through. The next look at home does it then.
        try? await client.saveBookmark(songID: song, comment: address.comment)
    }

    /// Whoever signs out is not called any more.
    func withdrawPushAddress() async {
        guard push.token != nil, isReachable, let client = library.client,
              let bookmarks = try? await client.bookmarks(timeout: 5),
              let mine = PushAddress.bookmark(of: preferences.deviceTag, in: bookmarks) else { return }
        try? await client.deleteBookmark(songID: mine.songID)
    }

    /// The system gives the app half a minute and may stop it as soon as this returns, so the music gets the time to begin.
    public func answerPush() async -> Bool {
        do { try await carryOutRequests() } catch { return false }
        for _ in 0..<150 where player.intendsToPlay && !player.isPlaying { try? await Task.sleep(for: .milliseconds(100)) }
        return true
    }
}

/// What the system has to do with it.
@MainActor
struct PushAccess {
    /// How the app was signed. Nil where nothing can be received, for example on a Mac.
    var environment = (Bundle.main.object(forInfoDictionaryKey: "BackwaterPush") as? String).flatMap(PushAddress.Environment.init)
    var token: Data?

    #if os(iOS)
    var register: () -> Void = { UIApplication.shared.registerForRemoteNotifications() }
    /// The question comes up once. Without permission the app is woken all the same, only the text stays away.
    var askForAlerts: () -> Void = { UNUserNotificationCenter.current().requestAuthorization(options: .alert) { _, _ in } }
    #else
    var register: () -> Void = {}
    var askForAlerts: () -> Void = {}
    #endif
}
