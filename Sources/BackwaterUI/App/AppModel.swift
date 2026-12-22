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

    public private(set) var phase: Phase = .launching
    public private(set) var profile: ServerProfile?
    public private(set) var activeURL: URL?
    public private(set) var isReachable = true
    @ObservationIgnored private var probeGeneration = 0
    public private(set) var serverInfo: ServerInfo?
    public private(set) var isOnExpensiveNetwork = false

    public let preferences: Preferences
    public let player = Player()
    public let library: LibraryStore
    public let downloads: DownloadManager
    public let artwork: ArtworkLoader

    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let profileStore: JSONFileStore<ServerProfile>
    @ObservationIgnored private let queueStore: JSONFileStore<PlayerSnapshot>
    @ObservationIgnored private var credentials: SubsonicCredentials?
    @ObservationIgnored private var client: SubsonicClient?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var isPreview = false

    public init(paths: AppPaths = .standard, secrets: any SecretStore = KeychainSecretStore(),
                defaults: UserDefaults = .standard, backgroundDownloads: Bool = true) {
        self.paths = paths
        self.secrets = secrets
        preferences = Preferences(defaults: defaults)
        library = LibraryStore(paths: paths)
        downloads = DownloadManager(paths: paths, backgroundIdentifier: backgroundDownloads ? "app.backwater.downloads" : nil)
        artwork = ArtworkLoader(cacheDirectory: paths.artworkCache, pinnedDirectory: paths.pinnedArtwork)
        profileStore = JSONFileStore(url: paths.profile)
        queueStore = JSONFileStore(url: paths.queue)
        wire()
    }

    public var isOffline: Bool { preferences.offlineMode || !isReachable }
    public var isUsingLocalAddress: Bool { activeURL != nil && activeURL == profile?.localURL }

    public var visibleAlbums: [Album] { isOffline ? downloads.index.albums : library.albums }
    public var visibleArtists: [Artist] { isOffline ? downloads.index.artists : library.artists }

    private func wire() {
        library.isOffline = { [unowned self] in isOffline }
        library.onSongChanged = { [unowned self] in player.songUpdated($0) }
        library.offlinePlaylist = { [unowned self] in downloads.index.playlistDetail(id: $0) }
        player.hooks.url = { [unowned self] song in
            if let local = downloads.localURL(for: song) { return local }
            guard let client, !isOffline else { return nil }
            return client.streamURL(for: song, quality: isOnExpensiveNetwork ? preferences.cellularQuality : preferences.streamQuality)
        }
        player.hooks.lyrics = { [unowned self] in await library.lyrics(for: $0) }
        player.hooks.artwork = { [unowned self] song in
            guard let id = song.coverArt else { return nil }
            return await artwork.artwork(id: id, size: .large)
        }
        player.hooks.report = { [unowned self] song, submission in
            guard preferences.scrobble else { return }
            library.report(song: song, submission: submission)
        }
        player.hooks.persist = { [queueStore] snapshot in
            Task { try? await queueStore.save(snapshot) }
        }
        player.hooks.isStarred = { [unowned self] in library.starredSongs.contains($0.id) }
        player.hooks.setStarred = { [unowned self] song, value in
            if library.starredSongs.contains(song.id) != value { library.toggleStar(song: song) }
        }
        downloads.requestBuilder = { [unowned self] song in
            guard let client, !isOffline else { return nil }
            let quality = preferences.downloadQuality
            return (client.streamURL(for: song, quality: quality), client.storedFileExtension(for: song, quality: quality))
        }
        downloads.pinArtwork = { [artwork] id in Task { await artwork.pin(id: id) } }
        downloads.unpinArtwork = { [artwork] id in Task { await artwork.unpin(id: id) } }
    }

    // MARK: Lifecycle

    public func start() async {
        guard !started else { return }
        started = true
        player.activateRemoteControls()
        downloads.allowsCellular = preferences.downloadOverCellular
        await downloads.load()
        await library.loadPending()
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
        async let connection: Void = refreshConnection()
        async let home: Void = library.refreshHome()
        async let all: Void = library.refreshLibrary()
        _ = await (connection, home, all)
    }

    private func activate(url: URL, credentials: SubsonicCredentials) async {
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
        }
    }

    public func refreshConnection() async {
        guard let profile, let credentials, !isPreview else { return }
        probeGeneration += 1
        let generation = probeGeneration
        let wasReachable = isReachable
        for candidate in profile.candidates {
            let probe = SubsonicClient(baseURL: candidate, credentials: credentials)
            let timeout: TimeInterval = candidate == profile.localURL && profile.remoteURL != nil ? 2.5 : 12
            let info = try? await probe.ping(timeout: timeout)
            guard generation == probeGeneration, !Task.isCancelled else { return }
            if let info {
                serverInfo = info
                let switched = candidate != activeURL
                if switched { await activate(url: candidate, credentials: credentials) }
                isReachable = true
                if !wasReachable || switched {
                    await library.flushPending()
                    await library.refreshHome()
                }
                if switched { await library.refreshLibrary() }
                return
            }
        }
        isReachable = false
    }

    public func appBecameActive() {
        guard phase == .ready else { return }
        scheduleConnectionRefresh()
    }

    // MARK: Account

    public func signIn(remote: String, local: String, username: String, password: String) async throws {
        let remoteURL = SubsonicClient.normalizedBaseURL(from: remote)
        let localURL = local.trimmingCharacters(in: .whitespaces).isEmpty ? nil : SubsonicClient.normalizedBaseURL(from: localAddress(local))
        guard remoteURL != nil || localURL != nil else { throw SubsonicError.invalidServerURL }
        let name = username.trimmingCharacters(in: .whitespaces)
        let credentials = SubsonicCredentials(username: name, password: password)
        var reached: URL?
        var failure: Error = SubsonicError.invalidServerURL
        for candidate in [localURL, remoteURL].compactMap({ $0 }) {
            do {
                serverInfo = try await SubsonicClient(baseURL: candidate, credentials: credentials)
                    .ping(timeout: candidate == localURL && remoteURL != nil ? 4 : 15)
                reached = candidate
                break
            } catch SubsonicError.wrongCredentials {
                throw SubsonicError.wrongCredentials
            } catch {
                failure = error
            }
        }
        guard let reached else { throw failure }
        let profile = ServerProfile(remoteURL: remoteURL, localURL: localURL, username: name)
        try await profileStore.save(profile)
        if let data = try? JSONEncoder().encode(credentials) {
            secrets.write(data, account: profile.id.uuidString)
        }
        self.profile = profile
        self.credentials = credentials
        await library.reset(cache: DiskCache(directory: paths.apiCache))
        await activate(url: reached, credentials: credentials)
        isReachable = true
        phase = .ready
        startMonitoring()
        Task {
            async let home: Void = library.refreshHome()
            async let all: Void = library.refreshLibrary()
            _ = await (home, all)
        }
    }

    private func localAddress(_ text: String) -> String {
        text.contains("://") ? text : "http://" + text.trimmingCharacters(in: .whitespaces)
    }

    public func signOut() async {
        player.stop()
        downloads.removeAll()
        await library.removeKeptLyrics()
        if let profile { secrets.delete(account: profile.id.uuidString) }
        await profileStore.delete()
        await queueStore.delete()
        await DiskCache(directory: paths.apiCache).removeAll()
        await artwork.clearCache()
        await artwork.setURLProvider(nil)
        await library.reset(cache: DiskCache(directory: paths.apiCache))
        library.client = nil
        client = nil
        credentials = nil
        profile = nil
        activeURL = nil
        serverInfo = nil
        preferences.offlineMode = false
        phase = .signedOut
    }

    public func clearCaches() async {
        await DiskCache(directory: paths.apiCache).removeAll()
        await artwork.clearCache()
    }

    public func cacheSize() async -> Int64 {
        let api = await DiskCache(directory: paths.apiCache).size()
        let art = await DiskCache(directory: paths.artworkCache).size()
        return api + art
    }

    // MARK: Playback shortcuts

    public func play(album: Album, startAt song: Song? = nil, shuffled: Bool = false) async {
        let songs = isOffline ? downloads.index.songs(inAlbum: album.id) : await library.songs(forAlbum: album)
        let playable = songs.isEmpty ? downloads.index.songs(inAlbum: album.id) : songs
        player.play(playable, startAt: song.flatMap { target in playable.firstIndex { $0.id == target.id } } ?? 0, shuffled: shuffled)
    }

    public func play(playlist: Playlist, shuffled: Bool = false) async {
        guard let detail = try? await library.playlistDetail(id: playlist.id) else { return }
        player.play(playable(detail.songs), shuffled: shuffled)
    }

    public func play(artist: Artist, shuffled: Bool = false) async {
        let songs = isOffline ? downloads.index.allSongs.filter { $0.artistId == artist.id } : await library.songs(forArtist: artist)
        player.play(songs, shuffled: shuffled)
    }

    public func play(songs: [Song], startAt song: Song? = nil, shuffled: Bool = false) {
        let list = playable(songs)
        guard !list.isEmpty else { return }
        player.play(list, startAt: song.flatMap { target in list.firstIndex { $0.id == target.id } } ?? 0, shuffled: shuffled)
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
        downloads.download(album: detail)
        await library.cacheLyrics(for: detail.songs)
    }

    public func download(playlist: Playlist) async {
        guard let detail = try? await library.playlistDetail(id: playlist.id) else { return }
        downloads.download(playlist: detail)
        await library.cacheLyrics(for: detail.songs)
    }

    public func download(songs: [Song]) async {
        downloads.download(songs)
        await library.cacheLyrics(for: songs)
    }

    // MARK: Previews

    public static func preview(playing: Bool = true, signedOut: Bool = false) -> AppModel {
        let model = AppModel(paths: .temporary(), secrets: MemorySecretStore(),
                             defaults: UserDefaults(suiteName: "backwater.preview.\(UUID().uuidString)") ?? .standard,
                             backgroundDownloads: false)
        model.isPreview = true
        model.started = true
        if signedOut {
            model.phase = .signedOut
            return model
        }
        model.profile = ServerProfile(remoteURL: URL(string: "https://music.example.org"), localURL: nil, username: "listener")
        model.serverInfo = ServerInfo(version: "1.16.1", type: "navidrome", serverVersion: "0.65.0", openSubsonic: true)
        DemoLibrary.install(in: model.library)
        model.phase = .ready
        if playing {
            let album = DemoLibrary.albums[0]
            let songs = DemoLibrary.songs(for: album)
            var queue = PlayQueue()
            queue.replace(with: songs, startAt: 1)
            model.player.hooks.lyrics = { _ in DemoLibrary.lyrics }
            model.player.restore(PlayerSnapshot(queue: queue, position: 47))
        }
        return model
    }
}
