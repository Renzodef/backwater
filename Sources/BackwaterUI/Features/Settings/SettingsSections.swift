import BackwaterKit
import SwiftUI

/// A button that shows it is working, or how much it is about.
struct SettingsAction: View {
    let title: LocalizedStringKey
    var isBusy = false
    var role: ButtonRole?
    var bytes: Int64?
    let action: () -> Void

    var body: some View {
        HStack {
            Button(title, role: role, action: action)
                .disabled(isBusy)
            Spacer()
            if isBusy {
                ProgressView().controlSize(.small)
            } else if let bytes {
                ByteCount(bytes: bytes).foregroundStyle(.secondary)
            }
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
            NavigationLink {
                AccountEditor()
            } label: {
                VStack(alignment: .leading, spacing: Theme.Space.hair) {
                    Text(verbatim: model.activeURL?.host() ?? model.profile?.displayHost ?? "")
                        .foregroundStyle(Theme.ink)
                    Text("\(model.profile?.username ?? ""), \(Text(model.connectionTitle))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkSoft)
                }
                .lineLimit(1)
            }
            HStack {
                Button("Sync now") { Task { await model.syncNow() } }
                    .disabled(model.isSyncing || preferences.offlineMode)
                Spacer()
                if model.isSyncing { ProgressView().controlSize(.small) } else { lastSync }
            }
            Toggle("Offline mode", isOn: $preferences.offlineMode)
            if model.library.hasPlayHistory {
                Toggle(isOn: $preferences.scrobble) {
                    Text("Play history")
                    Text("Recently played, Most played and Rediscover")
                }
            } else {
                LabeledContent {
                    Text("Not available")
                } label: {
                    Text("Play history")
                    Text("Turned off on your server, or still empty")
                }
            }
        } header: {
            Text("Server")
        } footer: {
            if model.isSignInRefused {
                Text("The server no longer accepts the saved password. Tap the server to enter the new one.").foregroundStyle(.red)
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

struct ListeningSection: View {
    @Binding var isMovingBand: Bool

    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Section {
            if model.serverConverts {
                Picker("Quality on Wi-Fi", selection: $preferences.streamQuality) { QualityOptions() }
                Picker("Quality on mobile data", selection: $preferences.cellularQuality) { QualityOptions() }
            } else {
                // Without a server that converts there is nothing to choose.
                LabeledContent {
                    Text(StreamQuality.original.title)
                } label: {
                    Text("Audio quality")
                    Text("Your server does not convert music.")
                }
            }
            EqualizerRows(isMoving: $isMovingBand)
            Toggle(isOn: $preferences.evenVolume) {
                Text("Even volume")
                Text("Brings songs to about the same loudness")
            }
        } header: {
            Text("Listening")
        }
        .onChange(of: preferences.evenVolume) { model.player.applyVolume() }
    }
}

struct AppearanceSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Section {
            Picker("Theme", selection: $preferences.appearance) {
                ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Albums", selection: $preferences.coverSize) {
                ForEach(CoverSize.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Size of the lyrics", selection: $preferences.lyricsSize) {
                ForEach(LyricsSize.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle(isOn: $preferences.popularSongs) {
                Text("Popular songs")
                Text("A star beside the most played songs of an album")
            }
            .onChange(of: preferences.popularSongs) { Task { await model.keepPopularSongs() } }
            SitesRow(sites: $preferences.sites)
        } header: {
            Text("Appearance")
        } footer: {
            Text("The stars come from ListenBrainz and MusicBrainz, which are asked without an account or a password. They see your IP address and the albums you open or download.")
        }
    }
}

/// The sites are ticked in a menu, so that they take one line and no page of their own.
private struct SitesRow: View {
    @Binding var sites: Set<MusicSite>

    var body: some View {
        LabeledContent {
            Menu {
                ForEach(MusicSite.Kind.allCases, id: \.self) { kind in
                    Section(kind.title) {
                        ForEach(kind.sites, id: \.self) { site in
                            Toggle(isOn: Binding { sites.contains(site) } set: { isOn in
                                if isOn { sites.insert(site) } else { sites.remove(site) }
                            }) { Text(verbatim: site.name) }
                        }
                    }
                }
            } label: {
                HStack(spacing: Theme.Space.tight) {
                    if sites.isEmpty { Text("Off") } else { Text(sites.count, format: .number) }
                    #if os(iOS)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    #endif
                }
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(.rect)
            }
            #if os(iOS)
            .menuActionDismissBehavior(.disabled)
            #endif
            .accessibilityLabel("Links to other sites")
        } label: {
            Text("Links to other sites")
            Text("On the pages of artists and albums, and in the menu of the player")
        }
    }
}

private extension MusicSite.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .knowledge: "About the music"
        case .concerts: "Concerts"
        case .listening: "Buy and listen"
        }
    }
}

struct DownloadsSection: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsFavorites = false
    @State private var confirmsRemoval = false

    var body: some View {
        @Bindable var preferences = model.preferences
        let downloads = model.downloads
        let favorites = Binding { preferences.downloadFavorites } set: { isOn in
            if isOn { confirmsFavorites = true } else { model.setDownloadsFavorites(false) }
        }
        Section("Downloads") {
            if model.serverConverts {
                Picker("Audio quality", selection: $preferences.downloadQuality) { QualityOptions() }
            }
            Toggle(isOn: favorites) {
                Text("Download favorites")
                Text("Songs come with their heart and go without it")
            }
            .modifier(FavoritesDownloadDialog(isPresented: $confirmsFavorites))
            Toggle("Download on mobile data", isOn: $preferences.downloadOverCellular)
            SettingsAction(title: "Remove all downloads", role: .destructive, bytes: downloads.index.totalBytes) { confirmsRemoval = true }
                .disabled(downloads.index.count == 0 && downloads.activeCount == 0 && downloads.failed.isEmpty)
                .confirmationDialog("Remove every download?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove all downloads", role: .destructive) { Task { await model.removeAllDownloads() } }
                } message: {
                    Text("The music stays on your server.")
                }
        }
        .onChange(of: preferences.downloadOverCellular) { _, value in downloads.allowsCellular = value }
    }
}

/// What Backwater keeps from the server to be quick. All of it comes back by itself.
struct CacheSection: View {
    let storage: StorageUse?
    let measure: () async -> Void

    @Environment(AppModel.self) private var model
    @State private var isClearing = false

    init(storage: StorageUse?, measure: @escaping () async -> Void) {
        self.storage = storage
        self.measure = measure
    }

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
            SettingsAction(title: "Refresh covers", isBusy: model.isRefreshingCovers) {
                Task {
                    await model.refreshCovers()
                    await measure()
                }
            }
            .disabled(model.isOffline)
            Picker("Space for covers", selection: limit) { limits }
            SettingsAction(title: "Clear cache", isBusy: isClearing, bytes: storage.map { $0.covers + $0.library }) {
                isClearing = true
                Task {
                    await model.clearCache()
                    await measure()
                    isClearing = false
                }
            }
            .disabled(model.isRefreshingCovers)
        } header: {
            Text("Covers and library data")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if model.coverRefreshFailed {
                    Text("Some covers could not be refreshed.")
                        .foregroundStyle(.red)
                }
                Text("What you clear comes back from your server by itself. Downloads stay.")
                AboutLine()
            }
        }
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
