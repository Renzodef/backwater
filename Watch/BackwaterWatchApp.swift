import BackwaterWatch
import SwiftUI

@main
struct BackwaterWatchApp: App {
    /// Made at once, because the system can start the app in the background, without a screen.
    private let link: PhoneLink

    init() {
        link = PhoneLink(model: .shared)
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView(model: .shared)
        }
        .backgroundTask(.urlSession(WatchModel.backgroundIdentifier)) {
            await WatchModel.shared.finishBackgroundWork()
        }
    }
}
