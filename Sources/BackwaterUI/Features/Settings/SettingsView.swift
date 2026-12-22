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

public struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var cacheBytes: Int64?
    @State private var confirmsSignOut = false

    public init() {}

    private var connection: LocalizedStringKey {
        if model.preferences.offlineMode { return "Offline mode" }
        if !model.isReachable { return "Unreachable" }
        return model.isUsingLocalAddress ? "Home network" : "Remote"
    }

    public var body: some View {
        @Bindable var preferences = model.preferences
        NavigationStack {
            Form {
                Section("Server") {
                    LabeledContent("Address") { Text(verbatim: model.activeURL?.host() ?? model.profile?.displayHost ?? "") }
                    LabeledContent("User") { Text(verbatim: model.profile?.username ?? "") }
                    LabeledContent("Connection") { Text(connection) }
                    if let info = model.serverInfo {
                        LabeledContent("Server version") {
                            Text(verbatim: [info.type?.capitalized, info.serverVersion].compactMap { $0 }.joined(separator: " "))
                        }
                    }
                    Toggle("Offline mode", isOn: $preferences.offlineMode)
                }
                Section {
                    Picker("On Wi-Fi", selection: $preferences.streamQuality) { qualities }
                    Picker("On mobile data", selection: $preferences.cellularQuality) { qualities }
                    Toggle("Send play history to the server", isOn: $preferences.scrobble)
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Original plays the file as it is on your server. Formats the device cannot play are converted automatically.")
                }
                Section("Downloads") {
                    Picker("Quality", selection: $preferences.downloadQuality) { qualities }
                    Toggle("Download on mobile data", isOn: $preferences.downloadOverCellular)
                    LabeledContent("On this device") {
                        Text(model.downloads.index.totalBytes, format: .byteCount(style: .file))
                    }
                }
                Section("Appearance") {
                    Picker("Theme", selection: $preferences.appearance) {
                        ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Storage") {
                    LabeledContent("Cache") {
                        if let cacheBytes {
                            Text(cacheBytes, format: .byteCount(style: .file))
                        } else {
                            ProgressView()
                        }
                    }
                    Button("Clear cache") {
                        Task {
                            await model.clearCaches()
                            cacheBytes = await model.cacheSize()
                        }
                    }
                }
                Section("About") {
                    LabeledContent("Version") { Text(verbatim: AppInfo.version) }
                    if let url = AppInfo.sourceURL {
                        Link("Source code", destination: url)
                    }
                    Text("Backwater is free and open source software, released under the MIT license. It is not affiliated with Navidrome.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Button("Sign out", role: .destructive) { confirmsSignOut = true }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    dismiss()
                    Task { await model.signOut() }
                }
            } message: {
                Text("Downloads on this device are removed. Nothing changes on your server.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
        .task { cacheBytes = await model.cacheSize() }
        .onChange(of: preferences.downloadOverCellular) { _, value in model.downloads.allowsCellular = value }
        .onChange(of: preferences.offlineMode) { _, value in
            if !value { Task { await model.refreshConnection() } }
        }
    }

    private var qualities: some View {
        ForEach(StreamQuality.allCases, id: \.self) { Text($0.title).tag($0) }
    }
}

struct PlaylistPickerSheet: View {
    let songs: [Song]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var isWorking = false

    init(songs: [Song]) {
        self.songs = songs
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New playlist", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(create)
                        Button("Create", action: create)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
                    }
                } footer: {
                    Text("\(songs.count) songs will be added.")
                }
                Section {
                    ForEach(model.library.playlists) { playlist in
                        Button {
                            add(to: playlist)
                        } label: {
                            HStack(spacing: Theme.Space.medium) {
                                ArtworkView(id: playlist.coverArt, size: .thumbnail, cornerRadius: 4)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: playlist.name)
                                        .foregroundStyle(Theme.ink)
                                    Text("\(playlist.songCount ?? 0) songs")
                                        .font(.footnote)
                                        .foregroundStyle(Theme.inkSoft)
                                }
                                Spacer()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                    }
                }
            }
            .navigationTitle("Add to playlist")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            if await model.library.createPlaylist(name: name, songs: songs) { dismiss() }
            isWorking = false
        }
    }

    private func add(to playlist: Playlist) {
        isWorking = true
        Task {
            if await model.library.add(songs, to: playlist) { dismiss() }
            isWorking = false
        }
    }
}
