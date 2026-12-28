import BackwaterGlance
import BackwaterUI
import SwiftUI

@main
struct BackwaterApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif

    init() {
        PlaybackActions.perform = { await AppModel.shared.perform($0) }
        #if os(macOS)
        AppModel.shared.quit = { NSApplication.shared.terminate(nil) }
        #endif
        // Siri learns the names of playlists and albums from here.
        AppModel.shared.onSynced = { BackwaterShortcuts.updateAppShortcutParameters() }
    }

    var body: some Scene {
        WindowGroup {
            BackwaterRootView(model: .shared)
            #if os(macOS)
                .frame(minWidth: 900, minHeight: 600)
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 780)
        .commands { PlaybackCommands(model: .shared) }
        #endif
    }
}
