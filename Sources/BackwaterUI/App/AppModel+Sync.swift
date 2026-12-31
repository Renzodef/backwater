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
        downloads.connectionReturned()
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
                await lookIntoUnclearAlbums()
                await updateFavoriteDownloads(removing: removing)
                await renewFailedDownloads()
                await keepPopularSongs()
            }
            #if os(iOS)
            SiriAccess.teach(self)
            #endif
            onSynced()
            Task { await checkConversion(after: trigger) }
            Task { await readRequests(isLooking: true) }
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

    /// Asks for the songs of downloaded albums where their number leaves open whether all of them are here.
    private func lookIntoUnclearAlbums() async {
        guard !isPreview else { return }
        for id in downloads.index.unclearAlbums.sorted() {
            guard phase == .ready, !isOffline else { return }
            _ = try? await library.albumDetail(id: id)
        }
    }

    /// A file that was replaced on the server has another number there, and the old one fails for ever.
    /// The new one comes in its place.
    private func renewFailedDownloads() async {
        guard !isPreview else { return }
        for (id, songs) in Dictionary(grouping: downloads.failedSongs, by: \.albumId) {
            guard phase == .ready, !isOffline else { return }
            guard let id, let current = try? await library.albumDetail(id: id).songs else { continue }
            let known = Set(current.map(\.id))
            downloads.renewFailed(songs.filter { !known.contains($0.id) }.compactMap { old in current.successor(of: old).map { (old, $0) } })
        }
    }

    public func retryFailedDownloads() async {
        await renewFailedDownloads()
        downloads.retryFailed()
    }

    // MARK: Favorites on the device

    /// Turning it on when it is already on brings back the favorites that are missing. Turning it off keeps the files.
    public func setDownloadsFavorites(_ value: Bool) {
        preferences.downloadFavorites = value
        guard value else { return }
        favoriteDownloads.forgetMissing(from: downloads.index)
        Task { await updateFavoriteDownloads(removing: false) }
    }

    /// Removes what the hearts have brought. What the user downloaded stays.
    public func removeFavoriteDownloads() {
        preferences.downloadFavorites = false
        downloads.withdraw(&favoriteDownloads)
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
        await library.cacheLyrics(for: plan.songs)
    }

    /// Downloads that the user starts belong to the user, also when a heart had started them before.
    func releaseFavorites(songs: [Song]) {
        var updated = favoriteDownloads
        updated.release(songs: songs)
        guard updated != favoriteDownloads else { return }
        favoriteDownloads = updated
        Task { try? await favoritesStore.save(updated) }
    }
}
