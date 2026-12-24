#if os(iOS)
import BackwaterUI
import Intents
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if CARPLAY_LYRICS
        CarPlayLyrics.install()
        #endif
        WristLink.open(for: .shared)
        return true
    }

    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        intent is INPlayMediaIntent ? SiriPlayback(model: .shared) : nil
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        AppModel.shared.downloads.backgroundCompletion = completionHandler
        Task { await AppModel.shared.start() }
    }
}

final class CarPlaySceneDelegate: BackwaterCarPlaySceneDelegate {}
#endif
