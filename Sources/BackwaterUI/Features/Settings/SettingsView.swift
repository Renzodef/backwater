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

/// The pages behind the first one, for what is rarely changed.
public enum SettingsPage: Hashable, Sendable {
    case server
    case account
    case quality
    case equalizer
    case downloads
    case storage
}

public struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsPage]
    @State private var storage: StorageUse?

    public init(path: [SettingsPage] = []) {
        self.path = path
    }

    public var body: some View {
        @Bindable var preferences = model.preferences
        NavigationStack(path: $path) {
            Form {
                ServerSection()
                Section {
                    QualityRow()
                    NavigationLink(value: SettingsPage.equalizer) {
                        LabeledContent("Equalizer") { Text(preferences.equalizer.preset.title) }
                    }
                    Toggle("Even volume", isOn: $preferences.evenVolume)
                } header: {
                    Text("Listening")
                } footer: {
                    VStack(alignment: .leading, spacing: Theme.Space.small) {
                        Text("Loud music is turned down, so you do not reach for the volume between one song and the next.")
                        HeadphoneNote()
                    }
                }
                #if os(iOS)
                SiriSection()
                #endif
                Section {
                    Picker("Theme", selection: $preferences.appearance) {
                        ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Size of the lyrics", selection: $preferences.lyricsSize) {
                        ForEach(LyricsSize.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle("Popular songs", isOn: $preferences.popularSongs)
                        .onChange(of: preferences.popularSongs) { Task { await model.keepPopularSongs() } }
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("A star marks the songs of an album that people play most. The numbers come from ListenBrainz, which is asked without an account or a password. If it does not recognize an album, MusicBrainz is asked in the same way. They see your IP address and the albums you open or download.")
                }
                Section {
                    NavigationLink(value: SettingsPage.downloads) {
                        LabeledContent("Downloads") { ByteCount(bytes: model.downloads.index.totalBytes) }
                    }
                    NavigationLink(value: SettingsPage.storage) {
                        LabeledContent("Covers and library data") { ByteCount(bytes: storage.map { $0.covers + $0.library }) }
                    }
                } header: {
                    Text("On this device")
                } footer: {
                    AboutLine()
                }
            }
            .settingsForm(title: "Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .server: ServerSettings(close: { dismiss() })
                case .account: AccountEditor()
                case .quality: QualitySettings()
                case .equalizer: EqualizerSettings()
                case .downloads: DownloadSettings()
                case .storage: StorageSettings(storage: storage, measure: measure)
                }
            }
        }
        .onChange(of: preferences.evenVolume) { model.player.applyVolume() }
        .onChange(of: model.serverConverts) { _, converts in
            if !converts { path.removeAll { $0 == .quality } }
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
