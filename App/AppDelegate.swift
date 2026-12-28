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
        if application.supportsMultipleScenes { AppModel.shared.quit = { [unowned self] in quit() } }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        AppModel.shared.pushTokenArrived(deviceToken)
    }

    /// Where an app can have several windows it may close them all, as if someone did it by hand. The system then ends the
    /// app, or puts it to sleep if it was in the background. An iPhone refuses that.
    private func quit() {
        let application = UIApplication.shared
        for session in application.openSessions where session.role == .windowApplication {
            application.requestSceneSessionDestruction(session, options: nil)
        }
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { completionHandler(await AppModel.shared.answerPush() ? .newData : .failed) }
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
