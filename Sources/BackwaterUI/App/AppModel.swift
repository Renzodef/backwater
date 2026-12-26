import Foundation
import Network
import Observation
import BackwaterKit

@MainActor
@Observable
public final class AppModel {
    public enum Phase: Equatable, Sendable {
        case launching
        case signedOut
        case ready
    }

    public static let shared = AppModel()

    public private(set) var phase: Phase = .launching {
        didSet { player.glance.onChange() }
    }
    public internal(set) var profile: ServerProfile?
    public private(set) var activeURL: URL?
    public internal(set) var isReachable = true
    /// The server answered, but it no longer accepts the saved password.
    public internal(set) var isSignInRefused = false
    public internal(set) var isSyncing = false
    public internal(set) var lastSyncFailed = false
    public internal(set) var isRefreshingCovers = false
    public internal(set) var coverRefreshFailed = false
    /// Changes when covers must be loaded again.
    public internal(set) var artworkRevision = 0
    /// Music from another device that can go on here.
    public internal(set) var queueElsewhere: QueueElsewhere?
    @ObservationIgnored var hasQueueToShare = false
    @ObservationIgnored var shareTask: Task<Void, Never>?
    @ObservationIgnored var lastQueueCheck = Date.distantPast
    @ObservationIgnored var probeGeneration = 0
    public private(set) var serverInfo: ServerInfo?
    public private(set) var isOnExpensiveNetwork = false

    public let preferences: Preferences
    public let player = Player()
    public let library: LibraryStore
    public let downloads: DownloadManager
    public let artwork: ArtworkLoader
    @ObservationIgnored let songsAhead: SongsAhead

    @ObservationIgnored let paths: AppPaths
    @ObservationIgnored let secrets: any SecretStore
    @ObservationIgnored let profileStore: JSONFileStore<ServerProfile>
    @ObservationIgnored private let queueStore: JSONFileStore<PlayerSnapshot>
    @ObservationIgnored let favoritesStore: JSONFileStore<FavoriteDownloads>
    @ObservationIgnored var favoriteDownloads = FavoriteDownloads()
    @ObservationIgnored var credentials: SubsonicCredentials?
    @ObservationIgnored private var client: SubsonicClient?
    @ObservationIgnored var syncTask: Task<Bool, Never>?
    @ObservationIgnored var syncLoop: Task<Void, Never>?
    @ObservationIgnored var needsAnotherSync = false
    @ObservationIgnored var isKeepingPopularSongs = false
    @ObservationIgnored var lastSyncAttempt = Date.distantPast
    @ObservationIgnored var syncFailures = 0
    @ObservationIgnored var isInBackground = false
    @ObservationIgnored public var isCarPlayConnected = false
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private(set) var isPreview = false

    public init(paths: AppPaths = .standard, secrets: any SecretStore = KeychainSecretStore(),
                defaults: UserDefaults = .standard, backgroundDownloads: Bool = true,
                listenBrainz: ListenBrainz = ListenBrainz(userAgent: AppInfo.userAgent)) {
        self.paths = paths
        self.secrets = secrets
        preferences = Preferences(defaults: defaults)
        library = LibraryStore(paths: paths, listenBrainz: listenBrainz)
        downloads = DownloadManager(paths: paths, backgroundIdentifier: backgroundDownloads ? "app.backwater.downloads" : nil)
        artwork = ArtworkLoader(cacheDirectory: paths.artworkCache, pinnedDirectory: paths.pinnedArtwork)
        songsAhead = SongsAhead(folder: paths.songsAhead)
        profileStore = JSONFileStore(url: paths.profile)
        queueStore = JSONFileStore(url: paths.queue)
        favoritesStore = JSONFileStore(url: paths.favoriteDownloads)
        wire()
    }

    public var isOffline: Bool { preferences.offlineMode || !isReachable }
    public var isWaitingForWiFi: Bool { isOnExpensiveNetwork && !preferences.downloadOverCellular }
    public var isUsingLocalAddress: Bool { activeURL != nil && activeURL == profile?.localURL }

    public var visibleAlbums: [Album] { isOffline ? downloads.lists.albums : library.albums }
    public var visibleArtists: [Artist] { isOffline ? downloads.lists.artists : library.artists }

    /// The player and the library may still be finishing something when the model goes, so nothing here counts on it.
    private func wire() {
        library.isOffline = { [weak self] in self?.isOffline ?? true }
        library.onSongChanged = { [weak self] in self?.player.songUpdated($0) }
        library.offlinePlaylist = { [weak self] in self?.downloads.index.playlistDetail(id: $0) }
        library.onStarsChanged = { [weak self] in
            Task { await self?.updateFavoriteDownloads(removing: false) }
        }
        library.onSongsLoaded = { [weak self] in self?.downloads.adoptTags(from: $0) }
        player.hooks.volume = { [weak self] song in
            guard let self, preferences.evenVolume else { return 1 }
            return EvenVolume.volume(for: song, inAlbum: player.queue.isPlayingAlbum)
        }
        player.applyEqualizer(preferences.equalizer)
        player.hooks.lyricsOffset = { [weak self] in self?.preferences.lyricsOffset(for: $0) ?? 0 }
        player.hooks.url = { [weak self] song in
            guard let self else { return nil }
            if let local = downloads.localURL(for: song) ?? songsAhead.file(for: song) { return local }
            guard let client, !isOffline else { return nil }
            return client.streamURL(for: song, quality: streamQuality, guessesLength: false)
        }
        player.hooks.prepareRetry = { [weak self] song in
            guard let self, downloads.localURL(for: song) == nil else { return true }
            songsAhead.discard(song)
            await refreshConnection()
            guard !isOffline else { return false }
            if client?.converts(song, quality: streamQuality) == true {
                await checkConversion(with: song, quality: streamQuality, isWaiting: true)
            }
            return true
        }
        player.hooks.canReturn = { [weak self] in self.map { !$0.preferences.offlineMode && $0.client != nil } ?? false }
        player.hooks.isOnDevice = { [weak self] song in
            guard let self else { return false }
            return downloads.localURL(for: song) != nil || songsAhead.file(for: song) != nil
        }
        player.hooks.fetchAhead = { [weak self] in
            guard let self else { return }
            let queue = player.queue
            songsAhead.keep(queue.upcoming(SongsAhead.count).map(\.song), besides: ([queue.current].compactMap { $0 } + queue.history.suffix(2)).map(\.song))
        }
        songsAhead.source = { [weak self] song in
            guard let self, let client, !isOffline, downloads.localURL(for: song) == nil else { return nil }
            let quality = streamQuality
            return DownloadSource(url: client.streamURL(for: song, quality: quality), fileExtension: client.storedFileExtension(for: song, quality: quality),
                                  isConverted: client.converts(song, quality: quality))
        }
        songsAhead.onReady = { [weak self] in self?.player.fileReady(for: $0) }
        player.hooks.lyrics = { [weak self] in self?.library.lyrics(for: $0) ?? .just(nil) }
        library.onNewTimings = { [weak self] in self?.setLyricsOffset(0, for: $0) }
        player.hooks.artwork = { [weak self] song in
            guard let self, let id = song.coverArt else { return nil }
            return await artwork.artwork(id: id, size: .large)
        }
        player.hooks.report = { [weak self] song, submission in
            guard let self, preferences.scrobble else { return }
            library.report(song: song, submission: submission)
        }
        player.hooks.persist = { [queueStore] snapshot in
            Task { try? await queueStore.save(snapshot) }
        }
        player.hooks.queueChanged = { [weak self] in self?.queueChanged() }
        player.hooks.isStarred = { [weak self] in self?.library.starredSongs.contains($0.id) ?? false }
        player.hooks.setStarred = { [weak self] song, value in
            guard let self else { return }
            if library.starredSongs.contains(song.id) != value { library.toggleStar(song: song) }
        }
        downloads.requestBuilder = { [weak self] song in
            guard let self, let client, !isOffline else { return nil }
            let quality = available(preferences.downloadQuality)
            return DownloadSource(url: client.streamURL(for: song, quality: quality), fileExtension: client.storedFileExtension(for: song, quality: quality),
                                  isConverted: client.converts(song, quality: quality))
        }
        downloads.onConversionRefused = { [weak self] in self?.useOriginals() }
        downloads.pinArtwork = { [artwork] id in Task { await artwork.pin(id: id) } }
        downloads.unpinArtwork = { [artwork] id in Task { await artwork.unpin(id: id) } }
    }

    // MARK: Quality

    /// False once the server has failed to convert a song, for example because it has no ffmpeg.
    public var serverConverts: Bool { preferences.serverConverts ?? true }

    private func available(_ quality: StreamQuality) -> StreamQuality { serverConverts ? quality : .original }

    private var streamQuality: StreamQuality {
        available(isOnExpensiveNetwork ? preferences.cellularQuality : preferences.streamQuality)
    }

    /// Settings only offer what the server can do, so it is asked once a day. A sync by hand asks again after a refusal.
    func checkConversion(after trigger: SyncTrigger) async {
        let isDue = Date().timeIntervalSince(preferences.conversionChecked ?? .distantPast) > 86_400
        guard isDue || (trigger == .manual && !serverConverts), let client, !isPreview,
              let songs = try? await client.randomSongs(count: 20),
              let song = songs.first(where: { client.mustConvert($0, quality: .low) }) else { return }
        await checkConversion(with: song, quality: .low)
    }

    /// Someone is waiting for this music, so it comes as it is. The next sync asks once more, in case the server was only busy.
    private func useOriginals() {
        preferences.serverConverts = false
        preferences.conversionChecked = nil
    }

    /// Asks for a converted song and reads only the start of the answer. A server that is busy or out of reach proves nothing.
    private func checkConversion(with song: Song, quality: StreamQuality, isWaiting: Bool = false) async {
        guard let client, !isOffline else { return }
        let request = URLRequest(url: client.streamURL(for: song, quality: quality), timeoutInterval: 8)
        let works: Bool
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            defer { bytes.task.cancel() }
            switch (response as? HTTPURLResponse)?.statusCode {
            case nil, 401, 403, 404: return
            case 429, 503:
                if isWaiting { useOriginals() }
                return
            default: break
            }
            var iterator = bytes.makeAsyncIterator()
            works = response.isMedia ? try await iterator.next() != nil : false
        } catch {
            return
        }
        // A file that is small enough already comes as it is, which does not show that converting works.
        guard self.client?.baseURL == client.baseURL, !works || client.mustConvert(song, quality: quality) else { return }
        preferences.serverConverts = works
        preferences.conversionChecked = Date()
    }

    // MARK: Lifecycle

    public func start() async {
        guard !started else { return }
        started = true
        player.activateRemoteControls()
        downloads.allowsCellular = preferences.downloadOverCellular
        await downloads.load()
        await library.loadPending()
        favoriteDownloads = await favoritesStore.load() ?? FavoriteDownloads()
        await artwork.setLimit(preferences.coverLimit.bytes)
        guard let profile = await profileStore.load(),
              let data = secrets.read(account: profile.id.uuidString),
              let credentials = try? JSONDecoder().decode(SubsonicCredentials.self, from: data),
              let first = profile.remoteURL ?? profile.localURL else {
            phase = .signedOut
            return
        }
        self.profile = profile
        self.credentials = credentials
        await activate(url: first, credentials: credentials)
        if let snapshot = await queueStore.load() { player.restore(snapshot) }
        phase = .ready
        startMonitoring()
        startSyncLoop()
        async let connection: Void = refreshConnection()
        async let firstSync: Bool = sync(.launch)
        _ = await (connection, firstSync)
        if !isOffline { downloads.retryFailed() }
        await lookForQueueElsewhere()
    }

    func activate(url: URL, credentials: SubsonicCredentials) async {
        let client = SubsonicClient(baseURL: url, credentials: credentials)
        self.client = client
        activeURL = url
        library.client = client
        await artwork.setURLProvider { id, size in client.coverArtURL(id: id, size: size) }
        player.sourcesChanged()
    }

    private func startMonitoring() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive
            Task { @MainActor in
                guard let self else { return }
                self.isOnExpensiveNetwork = expensive
                self.scheduleConnectionRefresh()
            }
        }
        monitor.start(queue: .global(qos: .utility))
        self.monitor = monitor
    }

    private func scheduleConnectionRefresh() {
        connectionTask?.cancel()
        connectionTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await refreshConnection()
            shareQueue()
            await lookForQueueElsewhere()
            if isReachable { await syncIfDue(after: Self.syncAfterReturn) }
        }
    }

    /// Looks for an address that answers. When a newer check replaces this one, its answer is awaited instead.
    public func refreshConnection() async {
        probeTask?.cancel()
        var awaited = Task { await probe() }
        probeTask = awaited
        await awaited.value
        while let latest = probeTask, latest != awaited {
            awaited = latest
            await latest.value
        }
    }

    private func probe() async {
        guard let profile, let credentials, !isPreview, !Task.isCancelled else { return }
        probeGeneration += 1
        let generation = probeGeneration
        let wasReachable = isReachable
        var isRefused = false
        for candidate in profile.candidates {
            let probe = SubsonicClient(baseURL: candidate, credentials: credentials)
            let timeout: TimeInterval = candidate == profile.localURL && profile.remoteURL != nil ? 2.5 : 12
            var info: ServerInfo?
            do {
                info = try await probe.ping(timeout: timeout)
            } catch SubsonicError.wrongCredentials {
                isRefused = true
            } catch {}
            guard generation == probeGeneration, !Task.isCancelled else { return }
            if let info {
                serverInfo = info
                let switched = candidate != activeURL
                if switched { await activate(url: candidate, credentials: credentials) }
                isReachable = true
                isSignInRefused = false
                if !wasReachable || switched {
                    player.sourcesChanged()
                    songsAhead.connectionReturned()
                    await syncAgain()
                }
                return
            }
        }
        isReachable = false
        isSignInRefused = isRefused
    }

    public func appBecameActive() {
        isInBackground = false
        guard phase == .ready else { return }
        scheduleConnectionRefresh()
    }

    public func appEnteredBackground() {
        isInBackground = true
    }

    // MARK: Account

    public func signIn(remote: String, local: String, username: String, password: String) async throws {
        let name = username.trimmingCharacters(in: .whitespaces)
        let profile = try newProfile(remote: remote, local: local, username: name)
        let credentials = SubsonicCredentials(username: name, password: password)
        let reached = try await reach(profile, credentials: credentials)
        try await profileStore.save(profile)
        if let data = try? JSONEncoder().encode(credentials) {
            secrets.write(data, account: profile.id.uuidString)
        }
        self.profile = profile
        self.credentials = credentials
        preferences.forgetConversion()
        await library.reset(cache: DiskCache(directory: paths.apiCache))
        await activate(url: reached, credentials: credentials)
        isReachable = true
        isSignInRefused = false
        phase = .ready
        startMonitoring()
        startSyncLoop()
        Task { await syncAgain(.launch) }
    }

    func newProfile(id: UUID = UUID(), remote: String, local: String, username: String) throws -> ServerProfile {
        func url(_ text: String, scheme: String) throws -> URL? {
            let text = text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            guard let url = SubsonicClient.normalizedBaseURL(from: text.contains("://") ? text : scheme + text) else {
                throw SubsonicError.invalidServerURL
            }
            return url
        }
        let profile = try ServerProfile(id: id, remoteURL: url(remote, scheme: "https://"), localURL: url(local, scheme: "http://"), username: username)
        guard !profile.candidates.isEmpty else { throw SubsonicError.invalidServerURL }
        return profile
    }

    /// The first address that answers and accepts the credentials.
    func reach(_ profile: ServerProfile, credentials: SubsonicCredentials) async throws -> URL {
        var failure: Error = SubsonicError.invalidServerURL
        for candidate in profile.candidates {
            do {
                serverInfo = try await SubsonicClient(baseURL: candidate, credentials: credentials)
                    .ping(timeout: candidate == profile.localURL && profile.remoteURL != nil ? 4 : 15)
                return candidate
            } catch SubsonicError.wrongCredentials {
                throw SubsonicError.wrongCredentials
            } catch {
                failure = error
            }
        }
        throw failure
    }

    public func signOut() async {
        player.stop()
        shareTask?.cancel()
        hasQueueToShare = false
        queueElsewhere = nil
        preferences.dismissedQueue = nil
        songsAhead.removeAll()
        player.glance.clear()
        #if os(iOS)
        SiriAccess.forget()
        #endif
        library.cancelLoading()
        preferences.downloadFavorites = false
        favoriteDownloads = FavoriteDownloads()
        await favoritesStore.delete()
        await removeAllDownloads()
        if let profile {
            secrets.delete(account: profile.id.uuidString)
            preferences.signedOutAccount = profile.id
        }
        await profileStore.delete()
        await queueStore.delete()
        await DiskCache(directory: paths.apiCache).removeAll()
        await artwork.clearCache()
        await artwork.setURLProvider(nil)
        await library.reset(cache: DiskCache(directory: paths.apiCache))
        await library.forgetPending()
        // A check that is still running must not bring the old account back.
        probeTask?.cancel()
        probeGeneration += 1
        library.client = nil
        client = nil
        credentials = nil
        profile = nil
        activeURL = nil
        serverInfo = nil
        preferences.offlineMode = false
        preferences.lastSync = nil
        preferences.forgetChoices()
        lastSyncFailed = false
        syncFailures = 0
        isSignInRefused = false
        phase = .signedOut
    }

    // MARK: Playback shortcuts

    public func play(album: Album, startAt song: Song? = nil, shuffled: Bool = false) async {
        let songs = await songs(of: album)
        player.play(songs, startAt: song.flatMap { target in songs.firstIndex { $0.id == target.id } }, shuffled: shuffled)
    }

    public func play(playlist: Playlist, shuffled: Bool = false) async {
        player.play(await songs(of: playlist), shuffled: shuffled, playlistID: playlist.id)
    }

    public func play(artist: Artist, shuffled: Bool = false) async {
        player.play(await songs(of: artist), shuffled: shuffled)
    }

    public func play(songs: [Song], startAt song: Song? = nil, shuffled: Bool = false, from playlist: Playlist? = nil) {
        let list = playable(songs)
        guard !list.isEmpty else { return }
        player.play(list, startAt: song.flatMap { target in list.firstIndex { $0.id == target.id } }, shuffled: shuffled,
                    playlistID: playlist?.id)
    }

    public func playable(_ songs: [Song]) -> [Song] {
        isOffline ? songs.filter { downloads.index.contains($0.id) } : songs
    }

    public func isPlayable(_ song: Song) -> Bool {
        !isOffline || downloads.index.contains(song.id)
    }

    // MARK: Download shortcuts

    public func download(album: Album) async {
        guard let detail = try? await library.albumDetail(id: album.id) else { return }
        releaseFavorites(songs: detail.songs)
        downloads.download(album: detail)
        if preferences.popularSongs { _ = await library.keepListens(of: detail.songs, on: detail.album) }
        await library.cacheLyrics(for: detail.songs)
    }

    public func download(playlist: Playlist) async {
        guard !playlist.isFavorites else {
            setDownloadsFavorites(true)
            return
        }
        guard let detail = try? await library.playlistDetail(id: playlist.id) else { return }
        releaseFavorites(songs: detail.songs)
        downloads.download(playlist: detail)
        await library.cacheLyrics(for: detail.songs)
    }

    public func download(songs: [Song]) async {
        releaseFavorites(songs: songs)
        downloads.download(songs)
        await library.cacheLyrics(for: songs)
    }

    // MARK: Previews

    public static func preview(playing: Bool = true, signedOut: Bool = false, stars: PreviewStars = .ready) -> AppModel {
        let model = AppModel(paths: .temporary(), secrets: MemorySecretStore(),
                             defaults: UserDefaults(suiteName: "backwater.preview.\(UUID().uuidString)") ?? .standard,
                             backgroundDownloads: false, listenBrainz: ListenBrainz(userAgent: "preview", transport: NoConnection(isSlow: stars == .looking)))
        model.isPreview = true
        model.started = true
        if signedOut {
            model.phase = .signedOut
            return model
        }
        model.profile = ServerProfile(remoteURL: URL(string: "https://music.example.org"), localURL: nil, username: "listener")
        model.serverInfo = ServerInfo(version: "1.16.1", type: "navidrome", serverVersion: "0.65.0", openSubsonic: true)
        DemoLibrary.install(in: model.library, hasStars: stars == .ready)
        model.phase = .ready
        if playing {
            let album = DemoLibrary.albums[0]
            let songs = DemoLibrary.songs(for: album)
            var queue = PlayQueue()
            queue.replace(with: songs, startAt: 1)
            model.player.hooks.lyrics = { _ in .just(DemoLibrary.lyrics) }
            model.player.restore(PlayerSnapshot(queue: queue, position: 47))
        }
        return model
    }
}
