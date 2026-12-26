import SwiftUI
#if os(iOS)
import SafariServices
#endif

extension OpenURLAction {
    /// Opens the page over the app on iPhone and iPad, and in the browser on a Mac.
    @MainActor func overApp(_ url: URL) {
        #if os(iOS)
        // The way of the system presents from below the player, where nothing can appear.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController else { return self(url) }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        top.present(SFSafariViewController(url: url), animated: true)
        #else
        self(url)
        #endif
    }
}
