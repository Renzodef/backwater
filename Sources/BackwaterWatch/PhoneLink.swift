#if os(watchOS)
import BackwaterGlance
import Foundation
import WatchConnectivity

/// The watch's end of the line to the iPhone.
public final class PhoneLink: NSObject, WCSessionDelegate {
    private let model: WatchModel

    @MainActor public init(model: WatchModel) {
        self.model = model
        super.init()
        model.send = { await Self.send($0) }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Nil when the iPhone is not near, or does not answer in time.
    private static func send(_ message: WristMessage) async -> WristReply? {
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable, let data = try? JSONEncoder().encode(message) else { return nil }
        let answer: Data? = await withCheckedContinuation { continuation in
            WCSession.default.sendMessageData(data) { continuation.resume(returning: $0) } errorHandler: { _ in continuation.resume(returning: nil) }
        }
        return answer.flatMap { try? JSONDecoder().decode(WristReply.self, from: $0) }
    }

    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        let isNear = session.isReachable
        Task { @MainActor in
            model.isPhoneNear = isNear
            await model.start()
            await take(context)
            await model.greet()
        }
    }

    public func sessionReachabilityDidChange(_ session: WCSession) {
        let isNear = session.isReachable
        Task { @MainActor in
            model.isPhoneNear = isNear
            if isNear { await model.greet() }
        }
    }

    public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in await take(applicationContext) }
    }

    @MainActor private func take(_ context: [String: Any]) async {
        guard let data = context["state"] as? Data, let state = try? JSONDecoder().decode(WristState.self, from: data) else { return }
        await model.take(state)
    }
}
#endif
