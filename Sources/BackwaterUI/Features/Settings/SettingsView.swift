import BackwaterKit
import SwiftUI

public enum AppInfo {
    public static let sourceURL = URL(string: "https://github.com/Renzodef/backwater")
    public static let privacyURL = URL(string: "https://github.com/Renzodef/backwater/blob/main/docs/privacy.md")
    private static var short: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    /// Services that are free to use ask apps to say who they are and where to find their makers.
    public static var userAgent: String { "Backwater/\(short) ( https://github.com/Renzodef/backwater )" }
    public static var version: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short) (\(build))"
    }
}

extension StreamQuality {
    var title: LocalizedStringKey {
        switch self {
        case .original: "Original"
        case .high: "High (320 kbps)"
        case .medium: "Medium (192 kbps)"
        case .low: "Low (128 kbps)"
        }
    }
}

extension AppearanceChoice {
    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

extension LyricsSize {
    var title: LocalizedStringKey {
        switch self {
        case .small: "Small"
        case .standard: "Standard"
        case .large: "Large"
        case .extraLarge: "Extra large"
        }
    }
}

/// Everything on one page. Only the address and the password open another one, because they have to be typed.
public struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var storage: StorageUse?
    @State private var isMovingBand = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                ServerSection()
                ListeningSection(isMovingBand: $isMovingBand)
                #if os(iOS)
                HeadphonesSection()
                SiriSection()
                #endif
                AppearanceSection()
                DownloadsSection()
                CacheSection(storage: storage, measure: measure)
            }
            .settingsForm(title: "Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // Pulling a band of the equalizer down must not pull the page down.
        .interactiveDismissDisabled(isMovingBand)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
        .task { await measure() }
    }

    private func measure() async {
        storage = await model.storageUse()
    }
}

extension View {
    func settingsForm(title: LocalizedStringKey) -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
