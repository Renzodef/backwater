import BackwaterKit
import Foundation

public enum SyncTrigger: Sendable {
    case launch
    case automatic
    case manual
}

extension AppModel {
    static let syncInterval: TimeInterval = 15 * 60
    static let syncAfterReturn: TimeInterval = 5 * 60
    static let syncRetry: TimeInterval = 60

    /// Reads the library from the server. A call made while a sync is running waits for that one.
    @discardableResult
    public func sync(_ trigger: SyncTrigger) async -> Bool {
        if let syncTask { return await syncTask.value }
        let task = Task { await performSync(trigger) }
        syncTask = task
        return await task.value
    }

    /// The button in Settings: checks the connection first, so it also works after the server was away.
    public func syncNow() async {
        await connectAndSync(.manual)
        if !isReachable { lastSyncFailed = true }
    }

    /// Sends what was waiting and catches up with the server.
    public func leftOfflineMode() async {
        await connectAndSync(.automatic)
    }

    private func connectAndSync(_ trigger: SyncTrigger) async {
        let previous = lastSyncAttempt
        await refreshConnection()
        // A connection that has just come back has already synced.
        guard isReachable, lastSyncAttempt == previous else { return }
        await sync(trigger)
    }

    /// For a server or address that has just changed: a sync that is already running starts over.
    func syncAgain(_ trigger: SyncTrigger = .automatic) async {
        needsAnotherSync = syncTask != nil
        library.cancelLoading()
        await sync(trigger)
    }

    private func performSync(_ trigger: SyncTrigger) async -> Bool {
        isSyncing = true
        defer {
            isSyncing = false
            syncTask = nil
        }
        let quietly = trigger != .launch
        // In offline mode this only shows the stored copy, so it does not count as a sync.
        let counts = !preferences.offlineMode
        var succeeded = false
        repeat {
            needsAnotherSync = false
            if counts { lastSyncAttempt = Date() }
            library.hasServerStars = false
            async let home = library.refreshHome(quietly: quietly)
            async let all = library.refreshLibrary(quietly: quietly)
            let results = await (home, all)
            succeeded = results.0 && results.1
        } while needsAnotherSync
        guard phase == .ready, counts else { return false }
        lastSyncFailed = !succeeded
        syncFailures = succeeded ? 0 : syncFailures + 1
        if succeeded {
            preferences.lastSync = Date()
            let removing = library.hasServerStars
            Task {
                await updateFavoriteDownloads(removing: removing)
                await keepPopularSongs()
            }
            #if os(iOS)
            SiriAccess.teach(self)
            #endif
            Task { await checkConversion(after: trigger) }
        }
        return succeeded
    }

    func startSyncLoop() {
        guard syncLoop == nil, !isPreview else { return }
        syncLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await self?.syncIfDue(after: Self.syncInterval)
            }
        }
    }

    private var isInUse: Bool {
        #if os(macOS)
        true
        #else
        !isInBackground || isCarPlayConnected
        #endif
    }

    func syncIfDue(after interval: TimeInterval) async {
        guard phase == .ready, isInUse, !preferences.offlineMode, !isPreview, !isSyncing else { return }
        let hasFailed = lastSyncFailed || !isReachable
        var wait = interval
        // A refused password does not get better by itself, so it is not tried every minute.
        if hasFailed, !isSignInRefused {
            // Without a server this is only a short check. A sync that keeps failing waits longer each time.
            let doublings = isReachable ? min(max(syncFailures - 1, 0), 8) : 0
            wait = min(interval, Self.syncRetry * pow(2, Double(doublings)))
        }
        guard Date().timeIntervalSince(lastSyncAttempt) >= wait else { return }
        guard hasFailed else {
            await sync(.automatic)
            return
        }
        lastSyncAttempt = Date()
        await connectAndSync(.automatic)
    }

    // MARK: Favorites on the device

    /// Turning it on when it is already on brings back the favorites that are missing. Turning it off keeps the files.
    public func setDownloadsFavorites(_ value: Bool) {
        preferences.downloadFavorites = value
        guard value else { return }
        favoriteDownloads.forgetMissing(from: downloads.index)
        Task { await updateFavoriteDownloads(removing: false) }
    }

    /// Removes what the hearts have brought, also albums. What the user downloaded stays.
    public func removeFavoriteDownloads() {
        preferences.downloadFavorites = false
        _ = downloads.apply(Starred(), to: &favoriteDownloads, removing: true)
        let updated = favoriteDownloads
        Task { try? await favoritesStore.save(updated) }
    }

    /// Removals wait for a sync, so a heart taken away by mistake can be put back first.
    func updateFavoriteDownloads(removing: Bool) async {
        guard preferences.downloadFavorites, phase == .ready, !isOffline, !isPreview else { return }
        let plan = downloads.apply(library.starred, to: &favoriteDownloads, removing: removing)
        favoriteDownloads.own(plan.songs.filter(downloads.isUnknown))
        if !plan.songs.isEmpty { downloads.download(plan.songs) }
        try? await favoritesStore.save(favoriteDownloads)
        var songs = plan.songs
        for album in plan.albums {
            // An album that is skipped here is tried again at the next sync.
            guard let detail = try? await library.albumDetail(id: album.id) else { continue }
            guard preferences.downloadFavorites, phase == .ready, !isOffline else { break }
            guard favoriteDownloads.needs(albumID: album.id), library.starredAlbums.contains(album.id) else { continue }
            favoriteDownloads.handle(albumID: album.id, isOwned: downloads.index.pinnedAlbums[album.id] == nil)
            favoriteDownloads.own(detail.songs.filter(downloads.isUnknown))
            downloads.download(album: detail)
            try? await favoritesStore.save(favoriteDownloads)
            songs += detail.songs
        }
        if !plan.albums.isEmpty { await keepPopularSongs() }
        await library.cacheLyrics(for: songs)
    }

    /// Downloads that the user starts belong to the user, also when a heart had started them before.
    func releaseFavorites(songs: [Song], albumID: String? = nil) {
        var updated = favoriteDownloads
        updated.release(songs: songs, albumID: albumID)
        guard updated != favoriteDownloads else { return }
        favoriteDownloads = updated
        Task { try? await favoritesStore.save(updated) }
    }

    // MARK: Account

    /// Moves to a new address or password without signing out, so downloads stay. An empty password keeps the current one.
    public func updateAccount(remote: String, local: String, password: String) async throws {
        guard let profile, let credentials else { throw SubsonicError.wrongCredentials }
        let updated = try newProfile(id: profile.id, remote: remote, local: local, username: profile.username)
        let newCredentials = password.isEmpty ? credentials : SubsonicCredentials(username: profile.username, password: password)
        let reached = try await reach(updated, credentials: newCredentials)
        guard self.profile?.id == profile.id else { return }
        try await profileStore.save(updated)
        if !password.isEmpty, let data = try? JSONEncoder().encode(newCredentials) {
            secrets.write(data, account: updated.id.uuidString)
        }
        if updated.remoteURL != profile.remoteURL || updated.localURL != profile.localURL {
            favoriteDownloads.releaseAll()
            try? await favoritesStore.save(favoriteDownloads)
        }
        probeGeneration += 1
        self.profile = updated
        self.credentials = newCredentials
        preferences.forgetConversion()
        await activate(url: reached, credentials: newCredentials)
        isReachable = true
        isSignInRefused = false
        downloads.restart()
        Task { await syncAgain() }
    }
}
