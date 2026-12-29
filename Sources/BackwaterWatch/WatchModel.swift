import BackwaterGlance
import BackwaterKit
import CoreGraphics
import Foundation
import ImageIO
import Observation

@MainActor
@Observable
public final class WatchModel {
    public static let shared = WatchModel(
        folder: ((try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory).appending(path: "Backwater"),
        secrets: KeychainSecretStore(), backgroundIdentifier: WatchModel.backgroundIdentifier)
    public nonisolated static let backgroundIdentifier = "app.backwater.watch.downloads"

    public private(set) var isStarted = false
    /// What the iPhone plays.
    public private(set) var phone: WristState?
    public internal(set) var isPhoneNear = false
    public private(set) var account: WristAccount?
    public private(set) var phoneCover: CGImage?
    public let music: WatchMusic
    public let player = WatchPlayer()

    // What the server has, for choosing.
    public private(set) var playlists: [WatchItem] = []
    public private(set) var albums: [WatchItem] = []
    public private(set) var isServerAway = false

    @ObservationIgnored var send: (WristMessage) async -> WristReply? = { _ in nil }
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let root: URL
    /// The folder of the server in use. The first server has none.
    @ObservationIgnored private var folder: String?
    @ObservationIgnored private var covers: DiskCache
    @ObservationIgnored private var client: SubsonicClient?
    @ObservationIgnored private var pictures: [String: CGImage] = [:]
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var connecting: Task<Bool, Never>?
    /// What was played and the server does not know yet.
    @ObservationIgnored private var plays = PendingActions()
    @ObservationIgnored private var playStore: JSONFileStore<PendingActions>
    @ObservationIgnored private var isSendingPlays = false

    init(folder: URL, secrets: any SecretStore, backgroundIdentifier: String?) {
        self.secrets = secrets
        root = folder
        covers = DiskCache(directory: folder.appending(path: "covers"))
        music = WatchMusic(folder: folder.appending(path: "music"), backgroundIdentifier: backgroundIdentifier)
        playStore = JSONFileStore(url: folder.appending(path: "plays.json"))
        player.played = { [weak self] in self?.count($0) }
        player.file = { [music] in music.file(for: $0) }
        player.cover = { [weak self] in await self?.cover($0.coverArt) }
        music.source = { [weak self] in self?.client?.streamURL(for: $0, quality: .original) }
    }

    // MARK: Lifecycle

    public func start() async {
        guard !isStarted else { return }
        if let data = secrets.read(account: "account"), let saved = try? JSONDecoder().decode(WristAccount.self, from: data) { use(saved) }
        if let folder = account?.folder {
            await open(folder)
        } else {
            await music.load()
            plays = await playStore.load() ?? PendingActions()
        }
        isStarted = true
    }

    /// The app is on the screen again.
    public func opened() async {
        await start()
        await greet()
        await sendPlays()
        await refreshKept()
    }

    public func finishBackgroundWork() async {
        await start()
        await music.finishBackgroundWork()
    }

    // MARK: The iPhone

    func greet() async {
        guard let reply = await send(.hello) else { return }
        await take(reply.state)
        if let account = reply.account, account != self.account {
            // The same person signed in again: the music stays. So does that of another server, in its own folder.
            if let old = self.account, old.id != account.id, old.folder == account.folder, Self.username(old) != Self.username(account) { forget() }
            if let data = try? JSONEncoder().encode(account) { secrets.write(data, account: "account") }
            use(account)
            if account.folder != folder { await open(account.folder) }
            music.tryAgain()
        }
        if let folders = reply.account?.folders { removeFolders(besides: folders) }
    }

    private func open(_ folder: String?) async {
        player.stop()
        self.folder = folder
        let place = folder.map { root.appending(path: $0) } ?? root
        covers = DiskCache(directory: place.appending(path: "covers"))
        playStore = JSONFileStore(url: place.appending(path: "plays.json"))
        plays = await playStore.load() ?? PendingActions()
        (playlists, albums, pictures) = ([], [], [:])
        lastRefresh = .distantPast
        await music.open(place.appending(path: "music"))
    }

    /// Servers that someone signed out of on the iPhone.
    private func removeFolders(besides folders: [String]) {
        let kept = Set((folders + [folder].compactMap { $0 }).map { URL(filePath: $0).lastPathComponent })
        let servers = root.appending(path: "servers")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: servers.path)) ?? [] where !kept.contains(name) {
            try? FileManager.default.removeItem(at: servers.appending(path: name))
        }
    }

    func take(_ state: WristState) async {
        if state.cover != phone?.cover { phoneCover = state.cover.flatMap(Self.image) }
        phone = state
        if let account, state.signedOut == account.id { forget() }
    }

    private static func username(_ account: WristAccount) -> String? {
        (try? JSONDecoder().decode(SubsonicCredentials.self, from: account.credentials))?.username
    }

    public func perform(_ action: PlaybackAction) async {
        if case .toggle = action { phone?.glance?.isPlaying.toggle() }
        if let reply = await send(.perform(action)) { await take(reply.state) }
    }

    // MARK: Plays

    private func count(_ song: Song) {
        guard let account, account.countsPlays != false else { return }
        plays.add(.scrobble(songID: song.id, at: Date()))
        Task {
            try? await playStore.save(plays)
            await sendPlays()
        }
    }

    /// Far from the server they wait here, with the time when they were played.
    private func sendPlays() async {
        guard !plays.isEmpty, !isSendingPlays, await connect(), !isSendingPlays, let client else { return }
        isSendingPlays = true
        defer { isSendingPlays = false }
        while let play = plays.removeFirst() {
            guard case .scrobble(let id, let date) = play else { continue }
            do {
                try await client.scrobble(songID: id, submission: true, at: date)
            } catch let error as SubsonicError where error.isConnectivity {
                plays.add(play)
                break
            } catch {}
        }
        try? await playStore.save(plays)
    }

    // MARK: The server

    private func use(_ account: WristAccount) {
        ServerGate.set([], for: self.account?.guarded)
        ServerGate.set(account.headers.flatMap { try? JSONDecoder().decode([ServerHeader].self, from: $0) } ?? [], for: account.guarded)
        self.account = account
        client = nil
        guard let credentials = try? JSONDecoder().decode(SubsonicCredentials.self, from: account.credentials), let first = account.addresses.first else { return }
        client = SubsonicClient(baseURL: first, credentials: credentials, clientName: "Backwater Apple Watch")
        connecting = nil
    }

    private func forget() {
        player.stop()
        music.removeAll()
        secrets.delete(account: "account")
        plays = PendingActions()
        Task { [playStore] in await playStore.delete() }
        account = nil
        client = nil
        playlists = []
        albums = []
        pictures = [:]
        Task { await covers.removeAll() }
    }

    /// Looks for the address that answers: the one at home or the one for everywhere.
    private func connect() async -> Bool {
        if let connecting { return await connecting.value }
        guard let account, let client else { return false }
        let task = Task {
            for address in account.addresses {
                let candidate = SubsonicClient(baseURL: address, credentials: client.credentials, clientName: client.clientName)
                guard (try? await candidate.ping(timeout: account.addresses.count > 1 && address == account.addresses.first ? 4 : 15)) != nil else { continue }
                if self.account == account { self.client = candidate }
                return true
            }
            return false
        }
        connecting = task
        let works = await task.value
        connecting = nil
        isServerAway = !works
        return works
    }

    public func loadChoices() async {
        guard await connect(), let client else { return }
        async let lists = client.playlists()
        async let newest = client.albums(.newest, size: 30)
        async let starred = client.starred()
        if let lists = try? await lists, let hearts = try? await starred {
            playlists = (hearts.songs.isEmpty ? [] : [Self.favorites(hearts.songs)]) + lists.map(WatchItem.playlist)
        }
        if let newest = try? await newest { albums = newest.map(WatchItem.album) }
    }

    public func search(_ text: String) async -> [WatchItem] {
        guard let client else { return [] }
        for query in SearchQuery.candidates(for: text) {
            if let found = try? await client.search(query, artistCount: 0, albumCount: 20, songCount: 0), !found.albums.isEmpty { return found.albums.map(WatchItem.album) }
        }
        return []
    }

    private static func favorites(_ songs: [Song]) -> WatchItem {
        .playlist(Playlist(id: WatchItem.favoritesID, name: "Favorites", songCount: songs.count))
    }

    /// False when the server did not answer. With `isFull` nothing happens if it does not fit, and the caller hears by how much.
    @discardableResult
    public func keep(_ item: WatchItem, isFull: ((SpaceShortage) -> Void)? = nil) async -> Bool {
        guard await connect(), let (kept, songs) = await content(of: item) else { return false }
        if let isFull, let shortage = music.shortage(for: songs) {
            isFull(shortage)
            return true
        }
        music.keep(kept, songs: songs)
        player.musicChanged()
        _ = await cover(item.coverArt)
        return true
    }

    /// As the server has it now.
    private func content(of item: WatchItem) async -> (WatchItem, [Song])? {
        guard let client else { return nil }
        switch item {
        case .album(let album): return (try? await client.album(id: album.id)).map { (.album($0.album), $0.songs) }
        case .playlist where item.isFavorites: return (try? await client.starred().songs).map { (Self.favorites($0), $0) }
        case .playlist(let playlist): return (try? await client.playlist(id: playlist.id)).map { (.playlist($0.playlist), $0.songs) }
        }
    }

    public func remove(_ item: WatchItem) {
        music.remove(item)
        player.musicChanged()
    }

    /// Playlists change on the server, so the ones on the watch follow, at most once an hour. Songs that failed are tried again each time.
    private func refreshKept() async {
        let isDue = Date().timeIntervalSince(lastRefresh) > 3600
        guard !music.items.isEmpty, isDue || !music.missing.isEmpty, await connect() else { return }
        if isDue {
            lastRefresh = Date()
            for item in music.items {
                if case .playlist = item { await keep(item) }
            }
        }
        music.tryAgain()
    }

    // MARK: Covers

    public func cover(_ id: String?) async -> CGImage? {
        guard let id else { return nil }
        if let picture = pictures[id] { return picture }
        var data = await covers.data(for: id)
        if data == nil, let url = client?.coverArtURL(id: id, size: 400), let (fresh, response) = try? await URLSession.server.data(for: ServerGate.request(for: url)), response.isMedia {
            data = fresh
            await covers.store(fresh, for: id)
        }
        guard let data, let picture = Self.image(data) else { return nil }
        if pictures.count > 60 { pictures.removeAll() }
        pictures[id] = picture
        return picture
    }

    private static func image(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}

extension WatchModel {
    /// Invented music, to draw the screens without a watch, an iPhone or a server.
    public static func preview(phone: WristState?, playlists: [WatchItem] = [], albums: [WatchItem] = [],
                               covers: [String: CGImage] = [:], kept: [(WatchItem, [Song])] = [], arriving: Int = 0) -> WatchModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "backwater-watch-\(UUID().uuidString)")
        let model = WatchModel(folder: folder, secrets: MemorySecretStore(), backgroundIdentifier: nil)
        model.phone = phone
        model.phoneCover = phone?.cover.flatMap(image)
        model.isPhoneNear = true
        model.account = WristAccount(id: UUID(), addresses: [], credentials: Data())
        model.playlists = playlists
        model.albums = albums
        model.pictures = covers
        model.isStarted = true
        model.music.furnish(kept, arriving: arriving)
        return model
    }
}

extension WatchMusic {
    /// Pretends that this music is here, except for the last songs of the last item.
    fileprivate func furnish(_ kept: [(WatchItem, [Song])], arriving: Int) {
        for (offset, (item, songs)) in kept.enumerated() {
            keep(item, songs: songs)
            for song in songs.dropLast(offset == kept.count - 1 ? arriving : 0) { pretend(song) }
        }
    }
}
