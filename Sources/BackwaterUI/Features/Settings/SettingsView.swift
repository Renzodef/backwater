import BackwaterKit
import SwiftUI

public enum AppInfo {
    public static let sourceURL = URL(string: "https://github.com/Renzodef/backwater")
    public static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"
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

extension VolumeLeveling {
    var title: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .song: "By song"
        case .album: "By album"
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

public struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var storage: StorageUse?
    @State private var confirmsSignOut = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                ServerSettings()
                LibrarySettings(storage: storage, measure: measure)
                PlaybackSettings()
                LyricsSettings()
                DownloadSettings()
                CoverSettings(storage: storage, measure: measure)
                AppearanceSettings()
                AboutSettings()
                Section {
                    Button("Sign out", role: .destructive) { confirmsSignOut = true }
                        .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                            Button("Sign out", role: .destructive) {
                                dismiss()
                                Task { await model.signOut() }
                            }
                        } message: {
                            Text("Downloads on this device are removed. Nothing changes on your server.")
                        }
                }
            }
            .settingsForm(title: "Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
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
