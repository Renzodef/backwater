#if os(iOS)
import BackwaterGlance
import BackwaterKit
import WatchConnectivity

/// The iPhone's end of the line to the Apple Watch: says what plays, and does what the watch asks.
public final class WristLink: NSObject, WCSessionDelegate {
    @MainActor private static var shared: WristLink?
    @MainActor private let model: AppModel
    @MainActor private var sent: WristState?

    /// Must happen while the app starts, because the watch can start it.
    @MainActor public static func open(for model: AppModel) {
        guard WCSession.isSupported(), shared == nil else { return }
        let link = WristLink(model: model)
        shared = link
        WCSession.default.delegate = link
        WCSession.default.activate()
    }

    @MainActor private init(model: AppModel) {
        self.model = model
        super.init()
        model.player.glance.onChange = { [weak self] in self?.update() }
    }

    @MainActor private var state: WristState {
        let isSignedIn = model.phase == .ready
        return WristState(isSignedIn: isSignedIn, signedOut: model.preferences.signedOutAccount, glance: isSignedIn ? model.player.glance.glance : nil,
                          cover: isSignedIn ? model.player.glance.smallCover : nil)
    }

    @MainActor private var account: WristAccount? {
        guard model.phase == .ready, let profile = model.profile, let credentials = model.credentials, let data = try? JSONEncoder().encode(credentials) else { return nil }
        var account = WristAccount(id: profile.id, addresses: profile.candidates, credentials: data, countsPlays: model.preferences.scrobble)
        let headers = model.headers(of: profile)
        if !headers.isEmpty { (account.headers, account.guarded) = (try? JSONEncoder().encode(headers), profile.remoteURL) }
        account.folder = profile.folder
        account.folders = model.servers.compactMap(\.folder)
        return account
    }

    @MainActor private func update() {
        let session = WCSession.default
        guard model.phase != .launching, session.activationState == .activated, session.isWatchAppInstalled else { return }
        let state = state
        guard state != sent, let data = try? JSONEncoder().encode(state), (try? session.updateApplicationContext(["state": data])) != nil else { return }
        sent = state
    }

    @MainActor private func answer(_ message: WristMessage) async -> WristReply? {
        _ = await model.readyForRequest()
        guard model.phase != .launching else { return nil }
        switch message {
        case .hello: return WristReply(state: state, account: account)
        case .perform(let action):
            await model.perform(action)
            return WristReply(state: state)
        }
    }

    public func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        Task { @MainActor in
            var reply: WristReply?
            if let message = try? JSONDecoder().decode(WristMessage.self, from: messageData) { reply = await answer(message) }
            replyHandler(reply.flatMap { try? JSONEncoder().encode($0) } ?? Data())
        }
    }

    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in update() }
    }

    public func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            sent = nil
            update()
        }
    }

    public func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch was put on.
    public func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
#endif
