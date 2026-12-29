import BackwaterKit
import Foundation
import Observation

/// An album or a playlist that can be kept on the watch.
public enum WatchItem: Codable, Hashable, Identifiable, Sendable {
    case album(Album)
    case playlist(Playlist)

    public static let favoritesID = "backwater.favorites"

    public var id: String {
        switch self {
        case .album(let album): "album." + album.id
        case .playlist(let playlist): "playlist." + playlist.id
        }
    }

    var title: String {
        switch self {
        case .album(let album): album.name
        case .playlist(let playlist): isFavorites ? String(localized: "Favorites") : playlist.name
        }
    }

    var artist: String? {
        if case .album(let album) = self { return album.artist }
        return nil
    }

    var coverArt: String? {
        switch self {
        case .album(let album): album.coverArt
        case .playlist(let playlist): isFavorites ? nil : playlist.coverArt
        }
    }

    var isFavorites: Bool {
        if case .playlist(let playlist) = self { return playlist.id == Self.favoritesID }
        return false
    }
}

/// The music on the watch. The system downloads it, also while the wrist is down and this app sleeps.
@MainActor
@Observable
public final class WatchMusic {
    public private(set) var index = DownloadIndex()
    /// Songs that are still to come, first come first served.
    public private(set) var missing: [Song] = []
    /// True while the next song waits because the watch has no room for it.
    public private(set) var isFull = false

    @ObservationIgnored var source: (Song) -> URL? = { _ in nil }
    /// How many bytes of music fit on the watch, asked with the number that is wanted.
    @ObservationIgnored var room: (Int64) -> Int64? = DeviceSpace.room
    @ObservationIgnored private var folder: URL
    @ObservationIgnored private var indexStore: JSONFileStore<DownloadIndex>
    @ObservationIgnored private var missingStore: JSONFileStore<[Song]>
    @ObservationIgnored private var transfers: Transfers!
    @ObservationIgnored private(set) var running: Set<String> = []
    @ObservationIgnored private(set) var lastBegin = Date.distantPast
    @ObservationIgnored private var failures: [String: Int] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(folder: URL, backgroundIdentifier: String?) {
        self.folder = folder
        indexStore = JSONFileStore(url: folder.appending(path: "index.json"))
        missingStore = JSONFileStore(url: folder.appending(path: "missing.json"))
        transfers = Transfers(identifier: backgroundIdentifier, staging: folder.appending(path: "staging")) { [weak self] id, file in
            Task { @MainActor in self?.finished(id, file: file) }
        }
    }

    func load() async {
        index = await indexStore.load() ?? DownloadIndex()
        missing = await missingStore.load() ?? []
        running = await transfers.running()
        resume()
    }

    /// Moves to the music of another server. What was still on its way starts again when that one is used again.
    func open(_ folder: URL) async {
        await saved()
        transfers.cancelAll()
        self.folder = folder
        indexStore = JSONFileStore(url: folder.appending(path: "index.json"))
        missingStore = JSONFileStore(url: folder.appending(path: "missing.json"))
        index = await indexStore.load() ?? DownloadIndex()
        missing = await missingStore.load() ?? []
        running = []
        failures = [:]
        resume()
    }

    // MARK: What is here

    public var items: [WatchItem] {
        index.pinnedPlaylists.values.sorted { ($0.id == WatchItem.favoritesID ? 0 : 1, $0.name) < ($1.id == WatchItem.favoritesID ? 0 : 1, $1.name) }.map(WatchItem.playlist)
            + index.pinnedAlbums.values.sorted { ($0.artist ?? "", $0.year ?? 0, $0.name) < ($1.artist ?? "", $1.year ?? 0, $1.name) }.map(WatchItem.album)
    }

    public func contains(_ item: WatchItem) -> Bool {
        switch item {
        case .album(let album): index.pinnedAlbums[album.id] != nil
        case .playlist(let playlist): index.pinnedPlaylists[playlist.id] != nil
        }
    }

    /// The songs that are ready, in their order.
    public func songs(of item: WatchItem) -> [Song] {
        switch item {
        case .album(let album): index.songs(inAlbum: album.id)
        case .playlist(let playlist): index.playlistDetail(id: playlist.id)?.songs ?? []
        }
    }

    /// Songs that are ready and songs in all.
    public func progress(of item: WatchItem) -> (ready: Int, all: Int) {
        let ready = songs(of: item).count
        switch item {
        case .album(let album): return (ready, ready + missing.count { $0.albumId == album.id })
        case .playlist(let playlist):
            let ids = Set(index.playlistSongs[playlist.id] ?? [])
            return (ready, ready + missing.count { ids.contains($0.id) })
        }
    }

    func file(for song: Song) -> URL? {
        guard let name = index.fileName(for: song.id) else { return nil }
        let url = folder.appending(path: "files").appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Space

    /// Not nil when the watch has no room for these songs next to what is still to come.
    func shortage(for songs: [Song]) -> SpaceShortage? {
        var known = Set(missing.map(\.id))
        let needed = songs.filter { !index.contains($0.id) && known.insert($0.id).inserted }.reduce(0) { $0 + ($1.size ?? 0) }
        let line = missing.reduce(0) { $0 + ($1.size ?? 0) }
        guard needed > 0 else { return nil }
        return SpaceShortage(needed: needed, room: room(needed + line), line: line)
    }

    // MARK: Changes

    /// Keeps it on the watch, or brings it up to date with the server.
    func keep(_ item: WatchItem, songs: [Song]) {
        switch item {
        case .album(let album): index.pin(album)
        case .playlist(let playlist): index.pin(playlist, songIDs: songs.map(\.id))
        }
        let known = Set(missing.map(\.id))
        var added: Set<String> = []
        missing += songs.filter { !index.contains($0.id) && !known.contains($0.id) && added.insert($0.id).inserted }
        clean()
        failures = [:]
        resume()
    }

    public func remove(_ item: WatchItem) {
        switch item {
        case .album(let album): index.unpinAlbum(album.id)
        case .playlist(let playlist): index.unpinPlaylist(playlist.id)
        }
        clean()
        resume()
    }

    func removeAll() {
        transfers.cancelAll()
        running = []
        missing = []
        index.removeAll()
        try? FileManager.default.removeItem(at: folder.appending(path: "files"))
        save()
    }

    /// Deletes the songs that no album and no playlist needs any more.
    private func clean() {
        for song in index.allSongs where !index.isKept(songID: song.id, albumID: song.albumId ?? "") {
            if let entry = index.remove(songID: song.id) { try? FileManager.default.removeItem(at: folder.appending(path: "files").appending(path: entry.fileName)) }
        }
        let unwanted = missing.filter { !index.isKept(songID: $0.id, albumID: $0.albumId ?? "") }.map(\.id)
        missing.removeAll { unwanted.contains($0.id) }
        transfers.cancel(Set(unwanted))
        running.subtract(unwanted)
        save()
    }

    // MARK: Transfers

    /// Songs that are asked for at the same time. The session cannot see to that: over HTTP/2 every request
    /// goes through one connection, so all of them would reach the server together.
    static let limit = 6
    /// While the app sleeps, nobody hands over the next song before all of these are done. So the system gets
    /// more of them, which begin one after another.
    static let aheadLimit = 24

    /// Hands the next songs that are missing to the system, which goes on while the app sleeps.
    func resume() {
        isFull = false
        guard !missing.isEmpty else { return }
        var free = room(missing.reduce(0) { $0 + ($1.size ?? 0) }).map { room in
            room - missing.filter { running.contains($0.id) }.reduce(0) { $0 + ($1.size ?? 0) }
        }
        for song in missing where !running.contains(song.id) && failures[song.id, default: 0] < 3 {
            guard running.count < Self.aheadLimit, let url = source(song) else { return }
            if let left = free {
                free = left - (song.size ?? 0)
                if left < song.size ?? 0 {
                    isFull = true
                    return
                }
            }
            var begin: Date?
            if running.count >= Self.limit {
                lastBegin = max(lastBegin, Date()) + song.downloadPace
                begin = lastBegin
            }
            running.insert(song.id)
            transfers.start(url, id: song.id, notBefore: begin)
        }
    }

    func tryAgain() {
        failures = [:]
        resume()
    }

    private func finished(_ id: String, file: URL?) {
        running.remove(id)
        guard let song = missing.first(where: { $0.id == id }) else {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }
        guard let file else {
            failures[id, default: 0] += 1
            Task {
                try? await Task.sleep(for: .seconds(3))
                resume()
            }
            return
        }
        let files = folder.appending(path: "files")
        let name = SafeFileName.make(id) + "." + (song.suffix?.lowercased() ?? "mp3")
        let target = files.appending(path: name)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        guard (try? FileManager.default.moveItem(at: file, to: target)) != nil else { return }
        let bytes = (try? target.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        missing.removeAll { $0.id == id }
        index.add(DownloadedSong(song: song, fileName: name, bytes: Int64(bytes)))
        save()
        resume()
    }

    func pretend(_ song: Song) {
        missing.removeAll { $0.id == song.id }
        index.add(DownloadedSong(song: song, fileName: song.id, bytes: 0))
    }

    private func save() {
        let (index, missing, previous) = (index, missing, saving)
        saving = Task { [indexStore, missingStore] in
            await previous?.value
            try? await indexStore.save(index)
            try? await missingStore.save(missing)
        }
    }

    /// Ends when everything known so far is written.
    func saved() async { await saving?.value }

    /// The system woke the app because transfers ended. It may sleep again once they are stored.
    func finishBackgroundWork() async {
        await transfers.settle()
        try? await Task.sleep(for: .milliseconds(200))
        await saved()
    }
}

/// The part that the system calls from its own threads.
private final class Transfers: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let staging: URL
    private let done: @Sendable (String, URL?) -> Void
    private let lock = NSLock()
    private var staged: [Int: URL] = [:]
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var session: URLSession!

    init(identifier: String?, staging: URL, done: @escaping @Sendable (String, URL?) -> Void) {
        self.staging = staging
        self.done = done
        super.init()
        let configuration = identifier.map(URLSessionConfiguration.background) ?? .ephemeral
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.allowsCellularAccess = false
        #if os(watchOS)
        configuration.sessionSendsLaunchEvents = true
        #endif
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func start(_ url: URL, id: String, notBefore begin: Date?) {
        let task = session.downloadTask(with: ServerGate.request(for: url))
        task.taskDescription = id
        task.earliestBeginDate = begin
        task.resume()
    }

    func running() async -> Set<String> {
        Set(await session.allTasks.compactMap(\.taskDescription))
    }

    func cancel(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        session.getAllTasks { tasks in
            for task in tasks where ids.contains(task.taskDescription ?? "") { task.cancel() }
        }
    }

    func cancelAll() {
        session.getAllTasks { $0.forEach { $0.cancel() } }
    }

    /// Ends when the system has told everything, or after a while if it had nothing to tell.
    func settle() async {
        Task {
            try? await Task.sleep(for: .seconds(8))
            release()
        }
        await withCheckedContinuation { continuation in lock.withLock { waiting.append(continuation) } }
    }

    private func release() {
        lock.withLock {
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        ServerGate.redirected(request, from: response.url)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard downloadTask.response?.isMedia == true else { return }
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let target = staging.appending(path: UUID().uuidString)
        guard (try? FileManager.default.moveItem(at: location, to: target)) != nil else { return }
        lock.withLock { staged[downloadTask.taskIdentifier] = target }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        let file = lock.withLock { staged.removeValue(forKey: task.taskIdentifier) }
        if (error as? URLError)?.code == .cancelled { return }
        done(id, file)
    }

    #if os(watchOS)
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { release() }
    #endif
}
