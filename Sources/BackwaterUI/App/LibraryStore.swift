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
    public internal(set) var discover: [Album] = []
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
        discover = []
        playlists = []
        setStarred(Starred())
        hasLoadedHome = false
        detailCache = [:]
    }

    // MARK: Loading

    private func load<Value: Codable & Sendable>(_ key: String, apply: @MainActor (Value) -> Void,
                                                 fetch: (SubsonicClient) async throws -> Value) async {
        if let cached = await cache.value(Value.self, for: key) { apply(cached) }
        guard let client, !isOffline() else { return }
        do {
            let fresh = try await fetch(client)
            apply(fresh)
            await cache.store(fresh, for: key)
        } catch let error as SubsonicError where !error.isConnectivity {
            notice = error.localizedDescription
        } catch {}
    }

    public func refreshHome() async {
        guard !isLoadingHome else { return }
        isLoadingHome = true
        defer {
            isLoadingHome = false
            hasLoadedHome = true
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.load("home.newest", apply: { self.recentlyAdded = $0 }) { try await $0.albums(.newest, size: 24) } }
            group.addTask { await self.load("home.recent", apply: { self.recentlyPlayed = $0 }) { try await $0.albums(.recent, size: 18) } }
            group.addTask { await self.load("home.frequent", apply: { self.mostPlayed = $0 }) { try await $0.albums(.frequent, size: 18) } }
            group.addTask { await self.load("home.random", apply: { self.discover = $0 }) { try await $0.albums(.random, size: 18) } }
            group.addTask { await self.refreshStarred() }
            group.addTask { await self.refreshPlaylists() }
        }
        await flushPending()
    }

    public func refreshLibrary() async {
        guard !isLoadingLibrary else { return }
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.load("artists", apply: { self.artists = $0 }) { try await $0.artists() } }
            group.addTask { await self.load("albums", apply: { self.albums = $0 }) { try await $0.allAlbums() } }
        }
    }

    public func refreshStarred() async {
        await load("starred", apply: { self.setStarred($0) }) { try await $0.starred() }
    }

    public func refreshPlaylists() async {
        await load("playlists", apply: { self.playlists = $0 }) { try await $0.playlists() }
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
            return try await detail("playlist.\(id)") { try await $0.playlist(id: id) }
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
        for song in songs {
            guard let lyrics = await lyrics(for: song) else { continue }
            await keptLyrics.store(lyrics, for: "lyrics.\(song.id)")
        }
    }

    func removeKeptLyrics() async {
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
        Task {
            await cache.store(updated, for: "starred")
            await send(.star(target, value))
        }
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

    func loadPending() async {
        pending = await pendingStore.load() ?? PendingActions()
    }

    public func flushPending() async {
        guard let client, !isOffline(), !pending.isEmpty else { return }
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
