import Foundation
import Observation
import BackwaterKit

@MainActor
@Observable
public final class LibraryStore {
    public internal(set) var artists: [Artist] = [] { didSet { updateArtistCovers() } }
    public internal(set) var albums: [Album] = [] {
        didSet {
            updateArtistCovers()
            updateHistory()
        }
    }
    public internal(set) var recentlyAdded: [Album] = []
    public internal(set) var recentlyPlayed: [Album] = [] { didSet { updateHistory() } }
    public internal(set) var mostPlayed: [Album] = []
    /// False when the server keeps no record of what was played, so nothing can be built on it.
    public private(set) var hasPlayHistory = false
    private var artistCovers: [String: String] = [:]
    public internal(set) var playlists: [Playlist] = []
    public internal(set) var starred = Starred()
    public private(set) var starredSongs: Set<String> = []
    public private(set) var isLoadingHome = false
    public private(set) var isLoadingLibrary = false
    public private(set) var hasLoadedHome = false
    public var notice: String?

    @ObservationIgnored var client: SubsonicClient?
    @ObservationIgnored var cache: DiskCache
    @ObservationIgnored let listenBrainz: ListenBrainz
    @ObservationIgnored var isOffline: () -> Bool = { false }
    @ObservationIgnored var onSongChanged: (Song) -> Void = { _ in }
    @ObservationIgnored var offlinePlaylist: (String) -> PlaylistDetail? = { _ in nil }
    /// What stays on the device with the downloads: lyrics and listen counts.
    @ObservationIgnored private var kept: DiskCache
    /// The words of a song came back with other times, so a correction made for the old ones no longer fits.
    @ObservationIgnored var onNewTimings: ((Song) -> Void)?
    @ObservationIgnored private var pending = PendingActions()
    @ObservationIgnored private var pendingStore: JSONFileStore<PendingActions>
    @ObservationIgnored private var detailCache: [String: AlbumDetail] = [:]
    @ObservationIgnored private var seeded: [String: Any] = [:]
    @ObservationIgnored var onStarsChanged: () -> Void = {}
    @ObservationIgnored var onSongsLoaded: ([Song]) -> Void = { _ in }
    @ObservationIgnored var onAlbumsLoaded: ([Album]) -> Void = { _ in }
    @ObservationIgnored var onAlbumOpened: (AlbumDetail) -> Void = { _ in }
    @ObservationIgnored private var shownKeys: Set<String> = []
    @ObservationIgnored private var starChanges = 0
    @ObservationIgnored private var starsInFlight = 0
    /// True once the server's list of favorites is the one shown. An empty or stored list must not remove downloads.
    @ObservationIgnored var hasServerStars = false
    @ObservationIgnored private var starsDiscarded = false
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var keptGeneration = 0
    @ObservationIgnored private var pageSearches: [String: Task<URL?, Never>] = [:]
    @ObservationIgnored private var homeTask: Task<Bool, Never>?
    @ObservationIgnored private var libraryTask: Task<Bool, Never>?

    public init(paths: AppPaths, listenBrainz: ListenBrainz = ListenBrainz(userAgent: AppInfo.userAgent)) {
        self.listenBrainz = listenBrainz
        let cache = DiskCache(directory: paths.apiCache)
        self.cache = cache
        // Builds 5 and 6 kept a copy of every song here.
        Task { await cache.remove("songs") }
        kept = DiskCache(directory: paths.pinnedLyrics)
        pendingStore = JSONFileStore(url: paths.pendingActions)
    }

    /// Moves to what is kept for another server.
    func open(_ place: AppPaths) async {
        keptGeneration += 1
        kept = DiskCache(directory: place.pinnedLyrics)
        pendingStore = JSONFileStore(url: place.pendingActions)
        await loadPending()
        await reset(cache: DiskCache(directory: place.apiCache))
    }

    /// Writes down what the server does not know yet, so it can be sent when this server is used again.
    func putAside() async {
        cancelLoading()
        await flushTask?.value
        try? await pendingStore.save(pending)
    }

    func reset(cache: DiskCache) async {
        self.cache = cache
        artists = []
        albums = []
        recentlyAdded = []
        recentlyPlayed = []
        mostPlayed = []
        playlists = []
        setStarred(Starred())
        hasLoadedHome = false
        detailCache = [:]
        shownKeys = []
        pageSearches = [:]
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
            group.addTask {
                await self.load("albums", quietly: quietly, apply: {
                    self.albums = $0
                    self.onAlbumsLoaded($0)
                }) { try await $0.allAlbums() }
            }
            return await group.reduce(true) { $0 && $1 }
        }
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

    /// The newest heart comes first.
    func setStarred(_ value: Starred) {
        starred = value
        starred.songs.sort { ($0.starred ?? .distantPast) > ($1.starred ?? .distantPast) }
        starredSongs = Set(value.songs.map(\.id))
    }

    func seed<Value>(_ key: String, _ value: Value) {
        seeded[key] = value
    }

    // MARK: Pictures and history

    private func updateArtistCovers() {
        var covers: [String: String] = [:]
        // From the oldest album to the newest, so the newest one stays. An artist's own picture replaces them all.
        for album in albums.sorted(by: { ($0.year ?? 0) < ($1.year ?? 0) }) {
            guard let cover = album.coverArt, !cover.isEmpty else { continue }
            for id in album.artists?.map(\.id) ?? [] { covers[id] = cover }
            if let id = album.artistId { covers[id] = cover }
        }
        for artist in artists {
            if let cover = artist.coverArt, !cover.isEmpty { covers[artist.id] = cover }
        }
        if covers != artistCovers { artistCovers = covers }
    }

    /// The picture of an artist, or the cover of one of their albums when the server has no picture.
    func cover(of artist: Artist) -> String? {
        if let cover = artist.coverArt, !cover.isEmpty { return cover }
        return artistCovers[artist.id]
    }

    private func updateHistory() {
        let value = recentlyPlayed.hasPlayHistory || albums.hasPlayHistory
        if value != hasPlayHistory { hasPlayHistory = value }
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
                onAlbumOpened(detail)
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

    /// The songs of an album that people play most, from the counts kept here or from ListenBrainz.
    /// Counts that give no star are asked for again every time, and all of them when `recalculating`.
    func popularSongs(of songs: [Song], on album: Album, recalculating: Bool = false) async -> AlbumStars {
        guard let comparison = PopularSongs.comparison(of: songs, on: album) else { return .missing(.unrecognized) }
        func stars(_ counts: ListenCounts) -> Set<String> { PopularSongs.pick(from: songs, by: comparison, listens: counts.listens) }
        let counts = await listens(for: comparison, albumID: album.id) { recalculating || stars($0).isEmpty }
        guard let counts else { return .missing(isOffline() ? .offline : .unanswered) }
        let found = stars(counts)
        guard found.isEmpty else { return .songs(found) }
        return .missing(counts.isRecognized ? .tooFewPlays : .unrecognized)
    }

    /// Keeps the counts of a downloaded album with it. An album that cannot be compared is noted too, so it is not looked up again.
    /// Returns false when ListenBrainz did not answer.
    func keepListens(of songs: [Song], on album: Album) async -> Bool {
        let generation = keptGeneration
        var counts = ListenCounts.nothing
        if let comparison = PopularSongs.comparison(of: songs, on: album) {
            guard let found = await listens(for: comparison, albumID: album.id), !found.isOutdated else { return false }
            counts = found
        }
        if generation == keptGeneration { await kept.store(counts, for: "listens.\(album.id)") }
        return true
    }

    func hasKeptListens(albumID: String) async -> Bool {
        guard let counts = await kept.value(ListenCounts.self, for: "listens.\(albumID)") else { return false }
        return !counts.listens.isEmpty && !counts.isOutdated
    }

    /// The counts kept here while they are fresh. Those that are `rejected` are no answer, so without a new one there is none.
    private func listens(for comparison: PopularSongs.Comparison, albumID: String,
                         rejected: (ListenCounts) -> Bool = { _ in false }) async -> ListenCounts? {
        let keys = comparison.keys
        let key = "listens.\(albumID)"
        let cache = cache
        var stored = seeded[key] as? ListenCounts
        if stored == nil { stored = await cache.value(ListenCounts.self, for: key) }
        if stored?.covers(keys) != true { stored = await kept.value(ListenCounts.self, for: key) }
        if let counts = stored, !counts.covers(keys) { stored = nil }
        guard !isOffline() else { return stored }
        let isRejected = stored.map(rejected) ?? false
        if stored?.isFresh() == true, !isRejected { return stored }
        if let listens = await listenBrainz.listens(for: comparison) {
            let fresh = ListenCounts(listens: listens)
            stored = fresh
            await cache.store(fresh, for: key)
            if await kept.value(ListenCounts.self, for: key) != nil { await kept.store(fresh, for: key) }
        } else if isRejected {
            return nil
        }
        return stored
    }

    // MARK: Rate Your Music

    /// Someone waits with a finger on the link.
    static let longestSearch: TimeInterval = 4

    /// The page of the artist or album, or a search on the site when nobody knows the page.
    /// Asks MusicBrainz the first time, and only when the link is opened.
    func rateYourMusicPage(of subject: RateYourMusic.Subject) async -> URL? {
        let search = RateYourMusic.search(for: subject)
        guard !isOffline() else { return search }
        let (first, answer) = AsyncStream.makeStream(of: URL?.self)
        // Goes on when it takes too long, so that the next tap finds the page.
        Task { answer.yield(await knownPage(of: subject)) }
        let limit = Task {
            try? await Task.sleep(for: .seconds(Self.longestSearch))
            answer.yield(nil)
        }
        defer { limit.cancel() }
        for await page in first { return page ?? search }
        return search
    }

    private func knownPage(of subject: RateYourMusic.Subject) async -> URL? {
        let key = switch subject {
        case .artist(let name, let id, _): "rateYourMusic.artist.\(id.flatMap { $0.isEmpty ? nil : $0 } ?? name)"
        case .album(let name, let artist, let id): "rateYourMusic.album.\(id.flatMap { $0.isEmpty ? nil : $0 } ?? "\(artist ?? "").\(name)")"
        }
        // A second tap waits for the answer to the first.
        let search = pageSearches[key] ?? Task { [cache, listenBrainz] in
            if let stored = await cache.value(RateYourMusic.Page.self, for: key), stored.isFresh() { return stored.url }
            guard let page = await listenBrainz.page(of: subject) else { return nil }
            await cache.store(page, for: key)
            return page.url
        }
        pageSearches[key] = search
        defer { pageSearches[key] = nil }
        return await search.value
    }

    public func artistDetail(id: String) async throws -> ArtistDetail {
        try await detail("artist.\(id)") { try await $0.artist(id: id) }
    }

    public func artistInfo(id: String) async -> ArtistInfo? {
        try? await detail("artistInfo.\(id)") { try await $0.artistInfo(id: id) }
    }

    public func playlistDetail(id: String) async throws -> PlaylistDetail {
        if id == Playlist.favoritesID { return PlaylistDetail(playlist: favorites, songs: starred.songs) }
        do {
            let detail = try await detail("playlist.\(id)") { try await $0.playlist(id: id) }
            onSongsLoaded(detail.songs)
            return detail
        } catch {
            if let stored = offlinePlaylist(id) { return stored }
            throw error
        }
    }

    /// The words that are kept here at once, and then those of the server when they are different.
    public func lyrics(for song: Song) -> AsyncStream<Lyrics?> {
        let (stream, continuation) = AsyncStream.makeStream(of: Lyrics?.self)
        let task = Task { @MainActor in
            let stored = await storedLyrics(for: song)
            if let stored { continuation.yield(stored) }
            do {
                let current = try await currentLyrics(for: song)
                if stored == nil || current != stored { continuation.yield(current) }
            } catch {
                if stored == nil { continuation.yield(nil) }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func storedLyrics(for song: Song) async -> Lyrics? {
        let key = "lyrics.\(song.id)"
        if let cached = await cache.value(Lyrics.self, for: key) { return cached }
        return await kept.value(Lyrics.self, for: key)
    }

    /// Asks the server, because the files there can get better words later. The copies here follow. Throws when there is no answer.
    private func currentLyrics(for song: Song) async throws -> Lyrics? {
        guard let client, !isOffline() else { throw SubsonicError.unreachable("") }
        let key = "lyrics.\(song.id)", generation = keptGeneration
        let stored = await storedLyrics(for: song)
        let current = try await client.lyrics(songID: song.id)
        try Task.checkCancellation()
        if let stored, stored.isSynced, stored.lines.map(\.start) != current?.lines.map(\.start) { onNewTimings?(song) }
        if let current {
            if stored != current { await cache.store(current, for: key) }
            if generation == keptGeneration, let copy = await kept.value(Lyrics.self, for: key), copy != current { await kept.store(current, for: key) }
        } else if stored != nil {
            await cache.remove(key)
            await kept.remove(key)
        }
        return current
    }

    public func cacheLyrics(for songs: [Song]) async {
        let generation = keptGeneration
        for song in songs {
            let lyrics: Lyrics?
            do { lyrics = try await currentLyrics(for: song) } catch { lyrics = await storedLyrics(for: song) }
            guard let lyrics else { continue }
            guard generation == keptGeneration else { return }
            await kept.store(lyrics, for: "lyrics.\(song.id)")
        }
    }

    func removeKept() async {
        keptGeneration += 1
        await kept.removeAll()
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
        let albums = detail.albums.sorted(by: SortChoice(key: .year, ascending: true))
        // A few at a time, because someone may be waiting for a long discography.
        var result: [Int: [Song]] = [:]
        await withTaskGroup(of: (Int, [Song]).self) { group in
            for (index, album) in albums.enumerated() {
                if index >= 4, let (done, songs) = await group.next() { result[done] = songs }
                group.addTask { (index, await self.songs(forAlbum: album)) }
            }
            for await (done, songs) in group { result[done] = songs }
        }
        return albums.indices.flatMap { result[$0] ?? [] }
    }

    func songs(ofGenre genre: String) async -> [Song] {
        (try? await client?.songs(ofGenre: genre)) ?? []
    }

    // MARK: Favourites

    public func toggleStar(song: Song) {
        let value = !starredSongs.contains(song.id)
        var updated = starred
        updated.songs.removeAll { $0.id == song.id }
        if value {
            var copy = song
            copy.starred = Date()
            updated.songs.insert(copy, at: 0)
        }
        commitStar(updated, [song.id], value)
    }

    /// Gives a heart to the songs that have none, in their order.
    func star(_ songs: [Song]) {
        let missing = songs.filter { !starredSongs.contains($0.id) }
        guard !missing.isEmpty else { return }
        var updated = starred
        let now = Date()
        updated.songs = missing.enumerated().map { index, song in
            var copy = song
            copy.starred = now.addingTimeInterval(-Double(index) / 1000)
            return copy
        } + updated.songs
        // The server dates each heart when it arrives, so the first song goes last.
        commitStar(updated, missing.reversed().map(\.id), true)
    }

    func unstar(_ songs: [Song]) {
        let ids = Set(songs.map(\.id)).intersection(starredSongs)
        guard !ids.isEmpty else { return }
        var updated = starred
        updated.songs.removeAll { ids.contains($0.id) }
        commitStar(updated, ids.sorted(), false)
    }

    private func commitStar(_ updated: Starred, _ songIDs: [String], _ value: Bool) {
        setStarred(updated)
        starChanges += 1
        starsInFlight += 1
        Task {
            await cache.store(updated, for: "starred")
            for id in songIDs { await send(.star(.song(id), value)) }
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
        let generation = keptGeneration
        Task {
            do {
                try await client.scrobble(songID: song.id, submission: submission)
            } catch let error as SubsonicError where error.isConnectivity {
                if submission, generation == keptGeneration { enqueue(.scrobble(songID: song.id, at: Date())) }
            } catch {}
        }
    }

    private func enqueue(_ action: PendingAction) {
        pending.add(action)
        let snapshot = pending
        let store = pendingStore
        Task { try? await store.save(snapshot) }
    }

    private func send(_ action: PendingAction) async {
        guard let client, !isOffline() else {
            enqueue(action)
            return
        }
        let generation = keptGeneration
        do {
            try await perform(action, client)
        } catch let error as SubsonicError where error.isConnectivity {
            // Another server would not know what this is about.
            if generation == keptGeneration { enqueue(action) }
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
        if playlist.isFavorites {
            star(songs)
            return true
        }
        return await mutate { try await $0.updatePlaylist(id: playlist.id, adding: songs.map(\.id)) }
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
