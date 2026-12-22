import BackwaterKit
import SwiftUI

/// A button that shows it is working.
struct SettingsAction: View {
    let title: LocalizedStringKey
    var isBusy = false
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        HStack {
            Button(title, role: role, action: action)
                .disabled(isBusy)
            Spacer()
            if isBusy { ProgressView().controlSize(.small) }
        }
    }
}

struct ByteCount: View {
    let bytes: Int64?

    var body: some View {
        if let bytes {
            Text(bytes, format: .byteCount(style: .file, spellsOutZero: false))
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

/// Shown while the chosen quality cannot be used.
private struct ConversionNote: View {
    var body: some View {
        Text("Your server cannot convert music right now, so Backwater uses the original files.")
            .foregroundStyle(Theme.ink)
    }
}

private struct QualityOptions: View {
    var body: some View {
        ForEach(StreamQuality.allCases, id: \.self) { Text($0.title).tag($0) }
    }
}

struct ServerSettings: View {
    @Environment(AppModel.self) private var model

    private var connection: LocalizedStringKey {
        if model.preferences.offlineMode { return "Offline mode" }
        if model.isSignInRefused { return "Sign-in refused" }
        if !model.isReachable { return "Unreachable" }
        return model.isUsingLocalAddress ? "Home network" : "Remote"
    }

    var body: some View {
        @Bindable var preferences = model.preferences
        Section {
            LabeledContent("Address") { Text(verbatim: model.activeURL?.host() ?? model.profile?.displayHost ?? "") }
            LabeledContent("User") { Text(verbatim: model.profile?.username ?? "") }
            LabeledContent("Connection") { Text(connection) }
            if let info = model.serverInfo {
                LabeledContent("Server version") {
                    Text(verbatim: [info.type?.capitalized, info.serverVersion].compactMap { $0 }.joined(separator: " "))
                }
            }
            NavigationLink("Address and password") { AccountEditor() }
            Toggle("Offline mode", isOn: $preferences.offlineMode)
        } header: {
            Text("Server")
        } footer: {
            if model.isSignInRefused {
                Text("The server no longer accepts the saved password. Enter the new one in “Address and password”.")
            }
        }
        .onChange(of: preferences.offlineMode) { _, isOffline in
            if !isOffline { Task { await model.leftOfflineMode() } }
        }
    }
}

struct LibrarySettings: View {
    let storage: StorageUse?
    let measure: () async -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            LabeledContent("Last sync") {
                if let date = model.preferences.lastSync {
                    TimelineView(.periodic(from: .now, by: 20)) { _ in
                        Text(date, format: .relative(presentation: .named))
                    }
                } else {
                    Text("Never")
                }
            }
            SettingsAction(title: "Sync now", isBusy: model.isSyncing) {
                Task {
                    await model.syncNow()
                    await measure()
                }
            }
            .disabled(model.preferences.offlineMode)
            LabeledContent("Saved library data") { ByteCount(bytes: storage?.library) }
            SettingsAction(title: "Clear library data") {
                Task {
                    await model.clearLibraryData()
                    await measure()
                }
            }
        } header: {
            Text("Library")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if model.lastSyncFailed, !model.preferences.offlineMode {
                    Text("The last sync did not finish.")
                        .foregroundStyle(.red)
                }
                Text("Backwater syncs when it opens and every 15 minutes while you use it. New files show up once your server has scanned them.")
            }
        }
    }
}

struct PlaybackSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Section {
            Picker("On Wi-Fi", selection: $preferences.streamQuality) { QualityOptions() }
            Picker("On mobile data", selection: $preferences.cellularQuality) { QualityOptions() }
            Toggle("Send play history to the server", isOn: $preferences.scrobble)
        } header: {
            Text("Playback")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if !model.serverConverts { ConversionNote() }
                Text("Original plays the file as it is on your server. Formats the device cannot play are converted automatically.")
            }
        }
        Section {
            Picker("Even volume", selection: $preferences.leveling) {
                ForEach(VolumeLeveling.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            LabeledContent("Sleep timer") {
                Menu {
                    SleepTimerOptions()
                } label: {
                    SleepTimerStatus()
                }
                .fixedSize()
            }
        } footer: {
            Text("Even volume reads the ReplayGain tags in your files and turns loud music down. Songs without tags are lowered by a typical amount.")
        }
        .onChange(of: preferences.leveling) { model.player.applyVolume() }
    }
}

struct SleepTimerOptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
            Button("\(minutes) minutes") { player.setSleepTimer(.at(Date(timeIntervalSinceNow: Double(minutes) * 60))) }
        }
        Button("At the end of the song") { player.setSleepTimer(.endOfSong) }
        if player.sleepTimer != nil {
            Divider()
            Button("Turn off", systemImage: "xmark") { player.setSleepTimer(nil) }
        }
    }
}

struct SleepTimerStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.player.sleepTimer {
        case .at(let date):
            Text(timerInterval: min(Date(), date)...date, countsDown: true)
                .monospacedDigit()
        case .endOfSong:
            Text("End of the song")
        case nil:
            Text("Off")
        }
    }
}

struct LyricsSettings: View {
    @Environment(AppModel.self) private var model

    private var timing: LocalizedStringKey {
        let offset = model.preferences.lyricsOffset
        let seconds = abs(offset).formatted(.number.precision(.fractionLength(1)))
        if abs(offset) < 0.05 { return "In time" }
        return offset > 0 ? "\(seconds) s earlier" : "\(seconds) s later"
    }

    var body: some View {
        @Bindable var preferences = model.preferences
        let offset = Binding { preferences.lyricsOffset } set: { preferences.lyricsOffset = ($0 * 10).rounded() / 10 }
        Section {
            Picker("Text size", selection: $preferences.lyricsSize) {
                ForEach(LyricsSize.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Stepper(value: offset, in: Preferences.lyricsOffsetRange, step: 0.1) {
                HStack {
                    Text("Timing")
                    Spacer()
                    Text(timing)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Lyrics")
        } footer: {
            Text("If the words come too soon or too late, for example over Bluetooth, move them here. It also applies to CarPlay.")
        }
        .onChange(of: preferences.lyricsOffset) { model.player.lyricsTimingChanged() }
    }
}

struct DownloadSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsFavorites = false
    @State private var confirmsRemoval = false

    var body: some View {
        @Bindable var preferences = model.preferences
        let downloads = model.downloads
        let favorites = Binding { preferences.downloadFavorites } set: { isOn in
            if isOn { confirmsFavorites = true } else { model.setDownloadsFavorites(false) }
        }
        Section {
            Picker("Quality", selection: $preferences.downloadQuality) { QualityOptions() }
            Toggle("Download on mobile data", isOn: $preferences.downloadOverCellular)
            Toggle("Download favorites", isOn: favorites)
                .confirmationDialog("Download your favorites?", isPresented: $confirmsFavorites, titleVisibility: .visible) {
                    Button("Download") { model.setDownloadsFavorites(true) }
                } message: {
                    Text("Favorite songs: \(model.library.starred.songs.count). Favorite albums: \(model.library.starred.albums.count). Make sure there is enough space.")
                }
            LabeledContent("On this device") { ByteCount(bytes: downloads.index.totalBytes) }
            SettingsAction(title: "Remove all downloads", role: .destructive) { confirmsRemoval = true }
                .disabled(downloads.index.count == 0 && downloads.activeCount == 0 && downloads.failed.isEmpty)
                .confirmationDialog("Remove every download?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove all downloads", role: .destructive) { Task { await model.removeAllDownloads() } }
                } message: {
                    Text("The music stays on your server.")
                }
        } header: {
            Text("Downloads")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if !model.serverConverts { ConversionNote() }
                Text("With “Download favorites”, a heart on a song or an album also downloads it. Without the heart it is removed at the next sync, unless you downloaded it yourself.")
            }
        }
        .onChange(of: preferences.downloadOverCellular) { _, value in downloads.allowsCellular = value }
    }
}

struct CoverSettings: View {
    let storage: StorageUse?
    let measure: () async -> Void

    @Environment(AppModel.self) private var model

    private var limits: some View {
        ForEach(CoverCacheLimit.allCases, id: \.self) { limit in
            if let bytes = limit.bytes {
                Text(bytes, format: .byteCount(style: .file)).tag(limit)
            } else {
                Text("No limit").tag(limit)
            }
        }
    }

    var body: some View {
        let limit = Binding { model.preferences.coverLimit } set: { value in
            Task {
                await model.setCoverLimit(value)
                await measure()
            }
        }
        Section {
            LabeledContent("On this device") { ByteCount(bytes: storage?.covers) }
            Picker("Limit", selection: limit) { limits }
            SettingsAction(title: "Refresh covers", isBusy: model.isRefreshingCovers) {
                Task {
                    await model.refreshCovers()
                    await measure()
                }
            }
            .disabled(model.isOffline)
            SettingsAction(title: "Clear cover cache") {
                Task {
                    await model.clearCovers()
                    await measure()
                }
            }
            .disabled(model.isRefreshingCovers)
        } header: {
            Text("Covers")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if model.coverRefreshFailed {
                    Text("Some covers could not be refreshed.")
                        .foregroundStyle(.red)
                }
                Text("Refreshing gets every cover from your server again, also for your downloads. The oldest covers are removed when the limit is reached.")
            }
        }
    }
}

struct AppearanceSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Section("Appearance") {
            Picker("Theme", selection: $preferences.appearance) {
                ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}

struct AboutSettings: View {
    var body: some View {
        Section("About") {
            LabeledContent("Version") { Text(verbatim: AppInfo.version) }
            if let url = AppInfo.sourceURL {
                Link("Source code", destination: url)
            }
            Text("Backwater is free and open source software, released under the MIT license. It is not affiliated with Navidrome.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
