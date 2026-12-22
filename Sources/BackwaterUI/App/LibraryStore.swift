import Foundation
import Observation
import BackwaterKit

@MainActor
@Observable
public final class LibraryStore {
    public internal(set) var artists: [Artist] = []
    public internal(set) var albums: [Album] = []
    public internal(set) var recentlyAdded: [Album] = []
    public internal(set) var recentlyPlayed: [Album] = []
    public internal(set) var mostPlayed: [Album] = []
    /// Every song. Empty until the list of songs has been opened once.
    public internal(set) var songs: [Song] = []
    /// How many songs have arrived while the list is being read. Nil when it is not.
    public private(set) var songsArrived: Int?
    public private(set) var songsFailed = false
    /// True from opening the list until it is complete, also while the stored copy is being read.
    public private(set) var isReadingSongs = false
    public internal(set) var playlists: [Playlist] = []
    public internal(set) var starred = Starred()
    public private(set) var starredSongs: Set<String> = []
    public private(set) var starredAlbums: Set<String> = []
    public private(set) var starredArtists: Set<String> = []
    public private(set) var isLoadingHome = false
    public private(set) var isLoadingLibrary = false
    public private(set) var hasLoadedHome = false
    public var notice: String?

    @ObservationIgnored var client: SubsonicClient?
    @ObservationIgnored var cache: DiskCache
    @ObservationIgnored var isOffline: () -> Bool = { false }
    @ObservationIgnored var onSongChanged: (Song) -> Void = { _ in }
    @ObservationIgnored var offlinePlaylist: (String) -> PlaylistDetail? = { _ in nil }
    @ObservationIgnored private let keptLyrics: DiskCache
    @ObservationIgnored private var pending = PendingActions()
    @ObservationIgnored private let pendingStore: JSONFileStore<PendingActions>
    @ObservationIgnored private var detailCache: [String: AlbumDetail] = [:]
    @ObservationIgnored private var seeded: [String: Any] = [:]
    @ObservationIgnored var onStarsChanged: () -> Void = {}
    @ObservationIgnored var onSongsLoaded: ([Song]) -> Void = { _ in }
    @ObservationIgnored private var shownKeys: Set<String> = []
    @ObservationIgnored private var starChanges = 0
    @ObservationIgnored private var starsInFlight = 0
    /// True once the server's list of favorites is the one shown. An empty or stored list must not remove downloads.
    @ObservationIgnored var hasServerStars = false
    @ObservationIgnored private var starsDiscarded = false
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var keptLyricsGeneration = 0
    @ObservationIgnored private var homeTask: Task<Bool, Never>?
    @ObservationIgnored private var libraryTask: Task<Bool, Never>?
    @ObservationIgnored private var songsTask: Task<Void, Never>?
    @ObservationIgnored private var songsKey: SongsKey?

    public init(paths: AppPaths) {
        cache = DiskCache(directory: paths.apiCache)
        keptLyrics = DiskCache(directory: paths.pinnedLyrics)
        pendingStore = JSONFileStore(url: paths.pendingActions)
    }

    func reset(cache: DiskCache) async {
        self.cache = cache
        artists = []
        albums = []
        recentlyAdded = []
        recentlyPlayed = []
        mostPlayed = []
        songs = []
        songsKey = nil
        songsFailed = false
        playlists = []
        setStarred(Starred())
        hasLoadedHome = false
        detailCache = [:]
        shownKeys = []
    }

    // MARK: Loading

    /// Shows the stored copy the first time, then the server's. Returns whether the server answered.
    private func load<Value: Codable & Sendable>(_ key: String, quietly: Bool, apply: @MainActor (Value) -> Void,
                                                 isCurrent: @MainActor (_ isFresh: Bool) -> Bool = { _ in true },
                                                 fetch: (SubsonicClient) async throws -> Value) async -> Bool {
        if !shownKeys.contains(key) {
            let cached = await cache.value(Value.self, for: key)
            if let cached, shownKeys.insert(key).inserted, isCurrent(false) { apply(cached) }
        }
        guard let client, !isOffline() else { return false }
        do {
            let fresh = try await fetch(client)
            guard client.baseURL == self.client?.baseURL, client.credentials == self.client?.credentials else { return false }
            guard isCurrent(true) else { return true }
            shownKeys.insert(key)
            apply(fresh)
            await cache.store(fresh, for: key)
            return true
        } catch let error as SubsonicError where !error.isConnectivity {
            if !quietly { notice = error.localizedDescription }
        } catch {}
        return false
    }

    /// Ends the requests of a server or address that is no longer used.
    func cancelLoading() {
        homeTask?.cancel()
        libraryTask?.cancel()
        songsTask?.cancel()
        flushTask?.cancel()
    }

    /// Waits for a request that is already running. One that was cancelled has no answer, so the caller starts again.
    private func running<Value>(_ task: () -> Task<Value, Never>?) async -> Value? {
        while let current = task() {
            let value = await current.value
            if !current.isCancelled { return value }
        }
        return nil
    }

    @discardableResult
    public func refreshHome(quietly: Bool = false) async -> Bool {
        if let result = await running({ homeTask }) { return result }
        let task = Task { await loadHome(quietly: quietly) }
        homeTask = task
        return await task.value
    }

    private func loadHome(quietly: Bool) async -> Bool {
        isLoadingHome = true
        defer {
            isLoadingHome = false
            hasLoadedHome = true
            homeTask = nil
        }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { await self.load("home.newest", quietly: quietly, apply: { self.recentlyAdded = $0 }) { try await $0.albums(.newest, size: 24) } }
            group.addTask { await self.load("home.recent", quietly: quietly, apply: { self.recentlyPlayed = $0 }) {
                await self.flushPending()
                return try await $0.albums(.recent, size: 18)
            } }
            group.addTask { await self.load("home.frequent", quietly: quietly, apply: { self.mostPlayed = $0 }) { try await $0.albums(.frequent, size: 18) } }
            group.addTask { await self.refreshStarred(quietly: quietly) }
            group.addTask { await self.refreshPlaylists(quietly: quietly) }
            return await group.reduce(true) { $0 && $1 }
        }
    }

    @discardableResult
    public func refreshLibrary(quietly: Bool = false) async -> Bool {
        if let result = await running({ libraryTask }) { return result }
        let task = Task { await loadLibrary(quietly: quietly) }
        libraryTask = task
        return await task.value
    }

    private func loadLibrary(quietly: Bool) async -> Bool {
        isLoadingLibrary = true
        defer {
            isLoadingLibrary = false
            libraryTask = nil
        }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { await self.load("artists", quietly: quietly, apply: { self.artists = $0 }) { try await $0.artists() } }
            group.addTask { await self.load("albums", quietly: quietly, apply: { self.albums = $0 }) { try await $0.allAlbums() } }
            return await group.reduce(true) { $0 && $1 }
        }
    }

    /// Tells whether the stored list of songs still belongs to the albums that are shown.
    private struct SongsKey: Codable, Equatable, Sendable {
        var albums: Int
        var songs: Int
        var newest: Date?
        /// When an album was last played, on any device, at the time the songs were read.
        var played: Date?

        func hasSameMusic(as other: SongsKey?) -> Bool {
            other.map { albums == $0.albums && songs == $0.songs && newest == $0.newest } == true
        }
    }

    private struct StoredSongs: Codable, Sendable {
        var key: SongsKey
        var songs: [Song]
    }

    /// Reads every song, which takes a while, so it only happens when the list is opened and the library has changed.
    public func loadSongs(again: Bool = false) async {
        while let current = songsTask {
            await current.value
            if !current.isCancelled { return }
        }
        guard !Task.isCancelled else { return }
        let task = Task { await readSongs(again: again) }
        songsTask = task
        await task.value
    }

    /// Shows the list kept on the device, without asking the server.
    func restoreSongs() async {
        guard songs.isEmpty, let stored = await cache.value(StoredSongs.self, for: Self.songsName), songs.isEmpty else { return }
        songs = stored.songs
        songsKey = stored.key
    }

    private static let songsName = "songs"

    private func readSongs(again: Bool) async {
        isReadingSongs = true
        defer {
            songsTask = nil
            songsArrived = nil
            isReadingSongs = false
        }
        await restoreSongs()
        guard let client, !isOffline(), !albums.isEmpty else { return }
        let key = SongsKey(albums: albums.count, songs: albums.reduce(0) { $0 + ($1.songCount ?? 0) }, newest: albums.compactMap(\.created).max(),
                           played: albums.compactMap(\.played).max())
        guard again || key != songsKey else { return }
        if !again, key.hasSameMusic(as: songsKey), await updatePlays(to: key, from: client) { return }
        songsFailed = false
        songsArrived = 0
        do {
            let fresh = try await client.allSongs { count in await self.countSongs(count) }
            guard client.baseURL == self.client?.baseURL, client.credentials == self.client?.credentials else { return }
            songs = fresh
            songsKey = key
            await cache.store(StoredSongs(key: key, songs: fresh), for: Self.songsName)
        } catch {
            songsFailed = !Task.isCancelled
        }
    }

    /// After listening only a few albums have other play counts, and asking for those is much quicker than reading everything.
    private func updatePlays(to key: SongsKey, from client: SubsonicClient) async -> Bool {
        let since = songsKey?.played ?? .distantPast
        let played = albums.filter { ($0.played ?? .distantPast) > since }
        guard played.count <= 40 else { return false }
        var fresh: [String: Song] = [:]
        for start in stride(from: 0, to: played.count, by: 4) {
            let details = await withTaskGroup(of: AlbumDetail?.self) { group in
                for album in played[start..<min(start + 4, played.count)] { group.addTask { try? await client.album(id: album.id) } }
                return await group.reduce(into: []) { $0.append($1) }
            }
            // The stored list is still good. The next time it is opened there is another chance.
            guard !Task.isCancelled, !details.contains(where: { $0 == nil }) else { return true }
            for song in details.compactMap({ $0 }).flatMap(\.songs) { fresh[song.id] = song }
        }
        guard client.baseURL == self.client?.baseURL, client.credentials == self.client?.credentials else { return true }
        songs = songs.map { fresh[$0.id] ?? $0 }
        songsKey = key
        await cache.store(StoredSongs(key: key, songs: songs), for: Self.songsName)
        return true
    }

    private func countSongs(_ count: Int) {
        if songsArrived != nil { songsArrived = count }
    }

    @discardableResult
    public func refreshStarred(quietly: Bool = false) async -> Bool {
        var succeeded = false
        repeat {
            let changes = starChanges
            starsDiscarded = false
            succeeded = await load("starred", quietly: quietly, apply: { self.setStarred($0) }, isCurrent: { isFresh in
                // A heart touched while the server was answering is newer than the answer.
                let isCurrent = self.starChanges == changes && self.starsInFlight == 0
                if isFresh {
                    self.hasServerStars = isCurrent
                    self.starsDiscarded = !isCurrent
                }
                return isCurrent
            }) {
                await self.flushPending()
                // Without a heart that is still waiting here, the server's list would be out of date.
                guard !self.pending.hasStars else { throw SubsonicError.unreachable("") }
                return try await $0.starred()
            }
        } while starsDiscarded && starsInFlight == 0
        return succeeded
    }

    @discardableResult
    public func refreshPlaylists(quietly: Bool = false) async -> Bool {
        await load("playlists", quietly: quietly, apply: { self.playlists = $0 }) { try await $0.playlists() }
    }

    func setStarred(_ value: Starred) {
        starred = value
        starredSongs = Set(value.songs.map(\.id))
        starredAlbums = Set(value.albums.map(\.id))
        starredArtists = Set(value.artists.map(\.id))
    }

    func seed<Value>(_ key: String, _ value: Value) {
        seeded[key] = value
    }

    // MARK: Details

    public func albumDetail(id: String) async throws -> AlbumDetail {
        let key = "album.\(id)"
        if let client, !isOffline() {
            do {
                let detail = try await client.album(id: id)
                await cache.store(detail, for: key)
                detailCache[id] = detail
                onSongsLoaded(detail.songs)
                return detail
            } catch let error as SubsonicError where error.isConnectivity {}
        }
        if let cached = detailCache[id] ?? seeded[key] as? AlbumDetail { return cached }
        if let cached = await cache.value(AlbumDetail.self, for: key) { return cached }
        throw SubsonicError.unreachable("")
    }

    public func cachedAlbumDetail(id: String) async -> AlbumDetail? {
        if let cached = detailCache[id] { return cached }
        return await cache.value(AlbumDetail.self, for: "album.\(id)")
    }

    public func artistDetail(id: String) async throws -> ArtistDetail {
        try await detail("artist.\(id)") { try await $0.artist(id: id) }
    }

    public func artistInfo(id: String) async -> ArtistInfo? {
        try? await detail("artistInfo.\(id)") { try await $0.artistInfo(id: id) }
    }

    public func topSongs(artist: Artist) async -> [Song] {
        (try? await detail("topSongs.\(artist.id)") { try await $0.topSongs(artistName: artist.name) }) ?? []
    }

    public func playlistDetail(id: String) async throws -> PlaylistDetail {
        do {
            let detail = try await detail("playlist.\(id)") { try await $0.playlist(id: id) }
            onSongsLoaded(detail.songs)
            return detail
        } catch {
            if let stored = offlinePlaylist(id) { return stored }
            throw error
        }
    }

    public func lyrics(for song: Song) async -> Lyrics? {
        let key = "lyrics.\(song.id)"
        if let cached = await cache.value(Lyrics.self, for: key) { return cached }
        if let kept = await keptLyrics.value(Lyrics.self, for: key) { return kept }
        guard let client, !isOffline(), let lyrics = try? await client.lyrics(songID: song.id) else { return nil }
        await cache.store(lyrics, for: key)
        return lyrics
    }

    public func cacheLyrics(for songs: [Song]) async {
        let generation = keptLyricsGeneration
        for song in songs {
            guard let lyrics = await lyrics(for: song) else { continue }
            guard generation == keptLyricsGeneration else { return }
            await keptLyrics.store(lyrics, for: "lyrics.\(song.id)")
        }
    }

    func removeKeptLyrics() async {
        keptLyricsGeneration += 1
        await keptLyrics.removeAll()
    }

    private func detail<Value: Codable & Sendable>(_ key: String, fetch: (SubsonicClient) async throws -> Value) async throws -> Value {
        if let client, !isOffline() {
            do {
                let value = try await fetch(client)
                await cache.store(value, for: key)
                return value
            } catch let error as SubsonicError where error.isConnectivity {}
        }
        if let value = seeded[key] as? Value { return value }
        if let cached = await cache.value(Value.self, for: key) { return cached }
        throw SubsonicError.unreachable("")
    }

    public func search(_ text: String) async throws -> SearchResults {
        guard let client else { return SearchResults() }
        return try await client.search(text)
    }

    public func songs(forAlbum album: Album) async -> [Song] {
        (try? await albumDetail(id: album.id))?.songs ?? []
    }

    public func songs(forArtist artist: Artist) async -> [Song] {
        guard let detail = try? await artistDetail(id: artist.id) else { return [] }
        var result: [Song] = []
        for album in detail.albums.sorted(by: SortChoice(key: .year, ascending: true)) {
            result += await songs(forAlbum: album)
        }
        return result
    }

    // MARK: Favourites

    public func isStarred(_ target: StarTarget) -> Bool {
        switch target {
        case .song(let id): starredSongs.contains(id)
        case .album(let id): starredAlbums.contains(id)
        case .artist(let id): starredArtists.contains(id)
        }
    }

    public func toggleStar(song: Song) {
        let value = !starredSongs.contains(song.id)
        var updated = starred
        updated.songs.removeAll { $0.id == song.id }
        if value {
            var copy = song
            copy.starred = Date()
            updated.songs.insert(copy, at: 0)
        }
        commitStar(updated, .song(song.id), value)
    }

    public func toggleStar(album: Album) {
        let value = !starredAlbums.contains(album.id)
        var updated = starred
        updated.albums.removeAll { $0.id == album.id }
        if value { updated.albums.insert(album, at: 0) }
        commitStar(updated, .album(album.id), value)
    }

    public func toggleStar(artist: Artist) {
        let value = !starredArtists.contains(artist.id)
        var updated = starred
        updated.artists.removeAll { $0.id == artist.id }
        if value { updated.artists.insert(artist, at: 0) }
        commitStar(updated, .artist(artist.id), value)
    }

    private func commitStar(_ updated: Starred, _ target: StarTarget, _ value: Bool) {
        setStarred(updated)
        starChanges += 1
        starsInFlight += 1
        Task {
            await cache.store(updated, for: "starred")
            await send(.star(target, value))
            starsInFlight -= 1
            starChanges += 1
            if starsDiscarded, starsInFlight == 0 { await refreshStarred(quietly: true) }
        }
        onStarsChanged()
    }

    func report(song: Song, submission: Bool) {
        guard let client else { return }
        if isOffline() {
            if submission { enqueue(.scrobble(songID: song.id, at: Date())) }
            return
        }
        Task {
            do {
                try await client.scrobble(songID: song.id, submission: submission)
            } catch let error as SubsonicError where error.isConnectivity {
                if submission { enqueue(.scrobble(songID: song.id, at: Date())) }
            } catch {}
        }
    }

    private func enqueue(_ action: PendingAction) {
        pending.add(action)
        let snapshot = pending
        Task { try? await pendingStore.save(snapshot) }
    }

    private func send(_ action: PendingAction) async {
        guard let client, !isOffline() else {
            enqueue(action)
            return
        }
        do {
            try await perform(action, client)
        } catch let error as SubsonicError where error.isConnectivity {
            enqueue(action)
        } catch {
            notice = error.localizedDescription
        }
    }

    private func perform(_ action: PendingAction, _ client: SubsonicClient) async throws {
        switch action {
        case .star(let target, let value):
            try await client.setStarred(value, target)
        case .scrobble(let songID, let date):
            try await client.scrobble(songID: songID, submission: true, at: date)
        }
    }

    /// What was not sent belongs to the account that is leaving.
    func forgetPending() async {
        flushTask?.cancel()
        await flushTask?.value
        pending = PendingActions()
        await pendingStore.delete()
    }

    func loadPending() async {
        pending = await pendingStore.load() ?? PendingActions()
    }

    /// Sends what was done offline. Whoever needs an up-to-date answer waits for this first.
    public func flushPending() async {
        if await running({ flushTask }) != nil { return }
        guard !pending.isEmpty else { return }
        let task = Task { await sendPending() }
        flushTask = task
        await task.value
    }

    private func sendPending() async {
        defer { flushTask = nil }
        guard let client, !isOffline() else { return }
        while let action = pending.removeFirst() {
            do {
                try await perform(action, client)
            } catch let error as SubsonicError where error.isConnectivity {
                pending.add(action)
                break
            } catch {}
        }
        try? await pendingStore.save(pending)
    }

    // MARK: Playlists

    public func createPlaylist(name: String, songs: [Song] = []) async -> Bool {
        await mutate { try await $0.createPlaylist(name: name, songIDs: songs.map(\.id)) }
    }

    public func add(_ songs: [Song], to playlist: Playlist) async -> Bool {
        await mutate { try await $0.updatePlaylist(id: playlist.id, adding: songs.map(\.id)) }
    }

    public func rename(_ playlist: Playlist, to name: String) async -> Bool {
        await mutate { try await $0.updatePlaylist(id: playlist.id, name: name) }
    }

    public func removeSongs(at indexes: [Int], from playlist: Playlist) async -> Bool {
        await mutate { try await $0.updatePlaylist(id: playlist.id, removingIndexes: indexes) }
    }

    public func reorder(_ playlist: Playlist, songs: [Song]) async -> Bool {
        await mutate { try await $0.replacePlaylistSongs(id: playlist.id, songIDs: songs.map(\.id)) }
    }

    public func delete(_ playlist: Playlist) async -> Bool {
        await mutate { try await $0.deletePlaylist(id: playlist.id) }
    }

    private func mutate(_ change: (SubsonicClient) async throws -> Void) async -> Bool {
        guard let client, !isOffline() else {
            notice = String(localized: "Playlists can be changed when the server is reachable.")
            return false
        }
        do {
            try await change(client)
            await refreshPlaylists()
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }
}
