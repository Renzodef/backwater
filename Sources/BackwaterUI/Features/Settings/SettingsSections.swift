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

/// Without a server that converts there is nothing to choose.
struct QualityRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.serverConverts {
            NavigationLink("Audio quality", value: SettingsPage.quality)
        } else {
            LabeledContent {
                Text(StreamQuality.original.title)
            } label: {
                Text("Audio quality")
                Text("Your server does not convert music.")
            }
        }
    }
}

private struct QualityOptions: View {
    var body: some View {
        ForEach(StreamQuality.allCases, id: \.self) { Text($0.title).tag($0) }
    }
}

/// The server, whether to use it, and when it was last asked.
struct ServerSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Section {
            NavigationLink(value: SettingsPage.server) {
                VStack(alignment: .leading, spacing: Theme.Space.hair) {
                    Text(verbatim: model.activeURL?.host() ?? model.profile?.displayHost ?? "")
                        .foregroundStyle(Theme.ink)
                    Text("\(model.profile?.username ?? ""), \(Text(model.connectionTitle))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkSoft)
                }
                .lineLimit(1)
            }
            Toggle("Offline mode", isOn: $preferences.offlineMode)
            HStack {
                Button("Sync now") { Task { await model.syncNow() } }
                    .disabled(model.isSyncing || preferences.offlineMode)
                Spacer()
                if model.isSyncing { ProgressView().controlSize(.small) } else { lastSync }
            }
        } footer: {
            if model.isSignInRefused {
                Text("The server no longer accepts the saved password. Enter the new one in “Address and password”.")
            } else if model.lastSyncFailed, !preferences.offlineMode {
                Text("The last sync did not finish.").foregroundStyle(.red)
            }
        }
        .onChange(of: preferences.offlineMode) { _, isOffline in
            if !isOffline { Task { await model.leftOfflineMode() } }
        }
    }

    @ViewBuilder private var lastSync: some View {
        if let date = model.preferences.lastSync {
            TimelineView(.periodic(from: .now, by: 20)) { _ in
                Text(date, format: .relative(presentation: .named))
            }
            .foregroundStyle(.secondary)
        }
    }
}

private extension AppModel {
    var connectionTitle: LocalizedStringKey {
        if preferences.offlineMode { return "Offline mode" }
        if isSignInRefused { return "Sign-in refused" }
        if !isReachable { return "Unreachable" }
        return isUsingLocalAddress ? "Home network" : "Remote"
    }
}

struct ServerSettings: View {
    let storage: StorageUse?
    let measure: () async -> Void
    let close: () -> Void

    @Environment(AppModel.self) private var model
    @State private var confirmsSignOut = false

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section {
                LabeledContent("Address") { Text(verbatim: model.activeURL?.host() ?? model.profile?.displayHost ?? "") }
                LabeledContent("User") { Text(verbatim: model.profile?.username ?? "") }
                LabeledContent("Connection") { Text(model.connectionTitle) }
                if let info = model.serverInfo {
                    LabeledContent("Server version") {
                        Text(verbatim: [info.type?.capitalized, info.serverVersion].compactMap { $0 }.joined(separator: " "))
                    }
                }
                NavigationLink("Address and password", value: SettingsPage.account)
            }
            Section {
                if model.library.hasPlayHistory {
                    Toggle("Play history", isOn: $preferences.scrobble)
                } else {
                    LabeledContent("Play history") { Text("Not available") }
                }
            } footer: {
                if model.library.hasPlayHistory {
                    Text("Your server counts what you play here, and the main screen shows Recently played, Most played and Rediscover.")
                } else {
                    Text("Your server has it turned off, or nothing was played yet. Once there is some, the main screen shows Recently played, Most played and Rediscover.")
                }
            }
            Section {
                LabeledContent("Saved library data") { ByteCount(bytes: storage?.library) }
                SettingsAction(title: "Clear library data") {
                    Task {
                        await model.clearLibraryData()
                        await measure()
                    }
                }
            } footer: {
                Text("Backwater syncs when it opens and every 15 minutes while you use it. New files show up once your server has scanned them.")
            }
            Section {
                Button("Sign out", role: .destructive) { confirmsSignOut = true }
                    .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                        Button("Sign out", role: .destructive) {
                            close()
                            Task { await model.signOut() }
                        }
                    } message: {
                        Text("Downloads on this device are removed. Nothing changes on your server.")
                    }
            }
        }
        .settingsForm(title: "Server")
    }
}

struct QualitySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section {
                Picker("On Wi-Fi", selection: $preferences.streamQuality) { QualityOptions() }
                Picker("On mobile data", selection: $preferences.cellularQuality) { QualityOptions() }
                Picker("Downloads", selection: $preferences.downloadQuality) { QualityOptions() }
            } footer: {
                Text("Original plays the file as it is on your server. Formats the device cannot play are converted automatically.")
            }
        }
        .settingsForm(title: "Audio quality")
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
        Form {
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
            } footer: {
                Text("If the words come too soon or too late, for example over Bluetooth, move them here. It also applies to CarPlay.")
            }
        }
        .settingsForm(title: "Lyrics")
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
        Form {
            Section {
                Toggle("Download favorites", isOn: favorites)
                    .modifier(FavoritesDownloadDialog(isPresented: $confirmsFavorites))
                Toggle("Download on mobile data", isOn: $preferences.downloadOverCellular)
            } footer: {
                Text("With “Download favorites”, a heart on a song or an album also downloads it. Without the heart it is removed at the next sync, unless you downloaded it yourself.")
            }
            Section {
                LabeledContent("On this device") { ByteCount(bytes: downloads.index.totalBytes) }
                SettingsAction(title: "Remove all downloads", role: .destructive) { confirmsRemoval = true }
                    .disabled(downloads.index.count == 0 && downloads.activeCount == 0 && downloads.failed.isEmpty)
                    .confirmationDialog("Remove every download?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                        Button("Remove all downloads", role: .destructive) { Task { await model.removeAllDownloads() } }
                    } message: {
                        Text("The music stays on your server.")
                    }
            }
        }
        .settingsForm(title: "Downloads")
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
        Form {
            Section {
                SettingsAction(title: "Refresh covers", isBusy: model.isRefreshingCovers) {
                    Task {
                        await model.refreshCovers()
                        await measure()
                    }
                }
                .disabled(model.isOffline)
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    if model.coverRefreshFailed {
                        Text("Some covers could not be refreshed.")
                            .foregroundStyle(.red)
                    }
                    Text("Gets every cover from your server again, also for your downloads.")
                }
            }
            Section {
                LabeledContent("On this device") { ByteCount(bytes: storage?.covers) }
                Picker("Limit", selection: limit) { limits }
                SettingsAction(title: "Clear cover cache") {
                    Task {
                        await model.clearCovers()
                        await measure()
                    }
                }
                .disabled(model.isRefreshingCovers)
            } footer: {
                Text("The oldest covers are removed when the limit is reached.")
            }
        }
        .settingsForm(title: "Covers")
    }
}

/// Version, license and source, small at the end of the first page.
struct AboutLine: View {
    var body: some View {
        VStack(spacing: Theme.Space.tight) {
            Text(verbatim: "Backwater \(AppInfo.version)")
            if let url = AppInfo.sourceURL {
                Link("Open source, MIT license", destination: url)
            }
            if let url = AppInfo.privacyURL {
                Link("Privacy policy", destination: url)
            }
            Text("Not affiliated with Navidrome.")
        }
        .font(.footnote)
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .padding(.top, Theme.Space.large)
    }
}

#if os(iOS)
/// Only there until someone has decided, because after that the choice is in the settings of iOS.
struct SiriSection: View {
    @Environment(AppModel.self) private var model
    @State private var canAsk = SiriAccess.canAsk

    var body: some View {
        if canAsk {
            Section {
                Button("Use with Siri") {
                    Task {
                        await SiriAccess.ask(for: model)
                        canAsk = SiriAccess.canAsk
                    }
                }
            } footer: {
                Text("Say “Play” with an artist, an album or a playlist, then “on Backwater”. Siri learns the names of your artists and playlists.")
            }
        }
    }
}
#endif
