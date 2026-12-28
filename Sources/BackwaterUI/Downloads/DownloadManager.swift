import Foundation
import Observation
import BackwaterKit

public enum DownloadState: Equatable, Sendable {
    case none
    case queued
    case downloading(Double)
    case downloaded
    case failed
}

struct DownloadJob: Codable, Sendable {
    var song: Song
    var fileExtension: String
    var isConverted: Bool?
    /// It began while nobody had the app open, and then the system takes its time.
    var isUnhurried: Bool?
}

public struct DownloadSource: Sendable {
    public var url: URL
    public var fileExtension: String
    /// True when the server has to convert the song first.
    public var isConverted: Bool
}

@MainActor
@Observable
public final class DownloadManager {
    public private(set) var index = DownloadIndex() { didSet { sortedLists = nil } }
    public private(set) var progress: [String: Double] = [:]
    public private(set) var failed: Set<String> = []
    /// What is on its way, in the order it was asked for.
    public private(set) var arriving: [Song] = []
    /// How many were asked for since nothing was on its way.
    private var asked = 0

    @ObservationIgnored public var requestBuilder: (Song) -> DownloadSource? = { _ in nil }
    /// Called when the server answers a request for a converted song with an error.
    @ObservationIgnored public var onConversionRefused: () -> Void = {}
    @ObservationIgnored public var pinArtwork: (String) -> Void = { _ in }
    @ObservationIgnored public var unpinArtwork: (String) -> Void = { _ in }
    @ObservationIgnored public var backgroundCompletion: (() -> Void)?
    @ObservationIgnored var isInBackground: () -> Bool = { false }

    /// The index as lists. Sorting them takes a while and the screens ask often, so they are kept until it changes.
    struct Lists {
        var albums: [Album]
        var artists: [Artist]
        var songs: [Song]
        var songIDs: Set<String>
        var albumIDs: Set<String>
        var artistIDs: Set<String>

        init(_ index: DownloadIndex) {
            albums = index.albums
            artists = index.artists
            songs = index.allSongs
            songIDs = Set(index.songs.keys)
            albumIDs = Set(albums.map(\.id))
            artistIDs = Set(artists.map(\.id))
        }
    }

    @ObservationIgnored private var sortedLists: Lists?

    var lists: Lists {
        // Reading the index is what makes a screen follow it.
        let index = index
        if let sortedLists { return sortedLists }
        let fresh = Lists(index)
        sortedLists = fresh
        return fresh
    }

    @ObservationIgnored private var paths: AppPaths
    @ObservationIgnored private var indexStore: JSONFileStore<DownloadIndex>
    @ObservationIgnored private var jobStore: JSONFileStore<[String: DownloadJob]>
    @ObservationIgnored private var jobs: [String: DownloadJob] = [:]
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private let sessionIdentifier: String?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var saveJobsTask: Task<Void, Never>?

    public init(paths: AppPaths, backgroundIdentifier: String? = nil) {
        self.paths = paths
        sessionIdentifier = backgroundIdentifier
        indexStore = JSONFileStore(url: paths.downloadIndex)
        jobStore = JSONFileStore(url: paths.downloadJobs)
    }

    public func load() async {
        index = await indexStore.load() ?? DownloadIndex()
        jobs = await jobStore.load() ?? [:]
        let session = makeSession()
        // The older a task, the lower its number.
        let running = await session.allTasks.sorted { $0.taskIdentifier < $1.taskIdentifier }
        for task in running where task.state == .running || task.state == .suspended {
            guard let id = task.taskDescription, let download = task as? URLSessionDownloadTask else { continue }
            tasks[id] = download
            progress[id] = progress[id] ?? 0
            if let song = jobs[id]?.song, !arriving.contains(where: { $0.id == id }) { expect([song]) }
        }
        for id in jobs.keys where tasks[id] == nil && !index.contains(id) {
            failed.insert(id)
        }
    }

    /// Moves to the music of another server. What is still on its way starts again when its own server comes back.
    func open(_ place: AppPaths) async {
        if place != paths {
            let running = tasks.values
            tasks = [:]
            progress = [:]
            expectNothing()
            running.forEach { $0.cancel() }
        }
        await saveTask?.value
        await saveJobsTask?.value
        if place != paths {
            jobs = [:]
            failed = []
            paths = place
            indexStore = JSONFileStore(url: place.downloadIndex)
            jobStore = JSONFileStore(url: place.downloadJobs)
        }
        await load()
    }

    private func makeSession() -> URLSession {
        if let session { return session }
        let configuration: URLSessionConfiguration
        if let sessionIdentifier {
            configuration = .background(withIdentifier: sessionIdentifier)
            configuration.sessionSendsLaunchEvents = true
            configuration.isDiscretionary = false
        } else {
            configuration = .default
        }
        configuration.httpMaximumConnectionsPerHost = 3
        configuration.allowsCellularAccess = true
        let created = URLSession(configuration: configuration, delegate: DownloadDelegate(manager: self), delegateQueue: nil)
        session = created
        return created
    }

    /// Downloads that are waiting start again, because the system keeps the rule they were created with.
    @ObservationIgnored public var allowsCellular = false {
        didSet { if allowsCellular != oldValue, !tasks.isEmpty { restart() } }
    }

    /// Errors arrive as JSON or XML, often with a successful status.
    // MARK: State

    public func state(for songID: String) -> DownloadState {
        if index.contains(songID) { return .downloaded }
        if let value = progress[songID] { return value > 0 ? .downloading(value) : .queued }
        if failed.contains(songID) { return .failed }
        return .none
    }

    public func localURL(for song: Song) -> URL? {
        guard let name = index.fileName(for: song.id) else { return nil }
        let url = paths.downloadFiles.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func isDownloaded(album: Album) -> Bool {
        guard let pinned = index.pinnedAlbums[album.id] else { return false }
        let stored = index.songs(inAlbum: album.id)
        guard !stored.isEmpty, !stored.contains(where: { progress[$0.id] != nil }) else { return false }
        return stored.count >= (pinned.songCount ?? album.songCount ?? 1) && !jobs.values.contains { $0.song.albumId == album.id }
    }

    public func isDownloaded(playlist: Playlist) -> Bool {
        index.isComplete(playlistID: playlist.id)
    }

    public func isComplete(_ songs: [Song]) -> Bool {
        !songs.isEmpty && songs.allSatisfy { index.contains($0.id) }
    }

    public func albumProgress(_ songs: [Song]) -> Double? {
        guard !songs.isEmpty else { return nil }
        let active = songs.contains { progress[$0.id] != nil }
        guard active else { return nil }
        let total = songs.reduce(0.0) { $0 + (index.contains($1.id) ? 1 : progress[$1.id] ?? 0) }
        return total / Double(songs.count)
    }

    public var activeCount: Int { progress.count }

    /// How far everything is that was asked for together.
    var overallProgress: Double {
        guard asked > 0, !arriving.isEmpty else { return 0 }
        return min(max((Double(asked - arriving.count) + progress.values.reduce(0, +)) / Double(asked), 0), 1)
    }

    var failedSongs: [Song] {
        failed.compactMap { jobs[$0]?.song }.sorted {
            ($0.album ?? "", $0.discNumber ?? 0, $0.track ?? 0, $0.id) < ($1.album ?? "", $1.discNumber ?? 0, $1.track ?? 0, $1.id)
        }
    }

    private func expect(_ songs: [Song]) {
        arriving += songs
        asked += songs.count
    }

    private func expectNothing() {
        arriving = []
        asked = 0
    }

    /// One less is on its way. What was cancelled no longer counts as asked for.
    private func settle(_ songID: String, isCancelled: Bool = false) {
        guard let place = arriving.firstIndex(where: { $0.id == songID }) else { return }
        arriving.remove(at: place)
        asked = arriving.isEmpty ? 0 : isCancelled ? asked - 1 : asked
    }

    // MARK: Commands

    public func download(_ songs: [Song]) {
        let session = makeSession()
        let isUnhurried = isInBackground()
        var begun: [Song] = []
        for song in songs where !index.contains(song.id) && tasks[song.id] == nil {
            guard let request = requestBuilder(song) else {
                failed.insert(song.id)
                continue
            }
            failed.remove(song.id)
            jobs[song.id] = DownloadJob(song: song, fileExtension: request.fileExtension, isConverted: request.isConverted,
                                        isUnhurried: isUnhurried)
            var urlRequest = ServerGate.request(for: request.url)
            urlRequest.allowsCellularAccess = allowsCellular
            let task = session.downloadTask(with: urlRequest)
            task.taskDescription = song.id
            tasks[song.id] = task
            progress[song.id] = 0
            begun.append(song)
            task.resume()
        }
        if !begun.isEmpty { expect(begun) }
        saveJobs()
    }

    public func download(album: AlbumDetail) {
        index.pin(album.album)
        saveIndex()
        if let cover = album.album.coverArt { pinArtwork(cover) }
        download(album.songs)
    }

    public func download(playlist: PlaylistDetail) {
        index.pin(playlist.playlist, songIDs: playlist.songs.map(\.id))
        saveIndex()
        download(playlist.songs)
    }

    public func cancel(songID: String) {
        tasks[songID]?.cancel()
        tasks[songID] = nil
        progress[songID] = nil
        jobs[songID] = nil
        failed.remove(songID)
        settle(songID, isCancelled: true)
        saveJobs()
    }

    /// Only what is on its way. What failed can still be tried again.
    func cancelAll() {
        for song in arriving { cancel(songID: song.id) }
    }

    public func remove(songIDs: [String]) {
        for id in songIDs {
            cancel(songID: id)
            guard let entry = index.remove(songID: id) else { continue }
            try? FileManager.default.removeItem(at: paths.downloadFiles.appending(path: entry.fileName))
            if let cover = entry.song.coverArt, !index.songs.values.contains(where: { $0.song.coverArt == cover }) {
                unpinArtwork(cover)
            }
        }
        saveIndex()
    }

    public func remove(album: Album) {
        index.unpinAlbum(album.id)
        let ids = index.songs(inAlbum: album.id).map(\.id) + jobs.values.filter { $0.song.albumId == album.id }.map(\.song.id)
        remove(songIDs: ids)
    }

    public func remove(playlist: PlaylistDetail) {
        index.unpinPlaylist(playlist.playlist.id)
        remove(songIDs: playlist.songs.map(\.id))
    }

    /// Applies the changes that the list of favorites asks for and returns what is left to download.
    func apply(_ starred: Starred, to favorites: inout FavoriteDownloads, removing: Bool) -> FavoriteDownloads.Plan {
        let plan = favorites.plan(for: starred, index: index, removing: removing)
        if !plan.removedSongs.isEmpty { remove(songIDs: plan.removedSongs) }
        return plan
    }

    /// True when the song is neither on the device nor waiting to be downloaded.
    func isUnknown(_ song: Song) -> Bool {
        !index.contains(song.id) && jobs[song.id] == nil
    }

    /// Starts every unfinished download again, because its address or password changed.
    func restart() {
        let known = Set(arriving.map(\.id))
        let songs = arriving + jobs.values.map(\.song).filter { !known.contains($0.id) }
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        progress.removeAll()
        expectNothing()
        download(songs)
    }

    /// Whatever begins in the background waits until it suits the system, for example for a charger.
    /// Once someone has the app open it need not, unless the first bytes are there already.
    func hurry() {
        let waiting = arriving.filter {
            jobs[$0.id]?.isUnhurried == true && progress[$0.id] == 0 && tasks[$0.id]?.countOfBytesReceived == 0
        }
        guard let first = waiting.first, requestBuilder(first) != nil else { return }
        for song in waiting {
            tasks[song.id]?.cancel()
            tasks[song.id] = nil
            progress[song.id] = nil
        }
        let ids = Set(waiting.map(\.id))
        arriving.removeAll { ids.contains($0.id) }
        asked -= waiting.count
        download(waiting)
    }

    func adoptTags(from songs: [Song]) {
        guard songs.contains(where: { index.contains($0.id) }) else { return }
        var updated = index
        guard updated.adoptTags(from: songs) else { return }
        index = updated
        saveIndex()
    }

    public func removeAll() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        for cover in index.coverIDs { unpinArtwork(cover) }
        index.removeAll()
        failed.removeAll()
        jobs.removeAll()
        progress.removeAll()
        expectNothing()
        try? FileManager.default.removeItem(at: paths.downloadFiles)
        saveIndex()
        saveJobs()
    }

    public func retryFailed() {
        let songs = failed.compactMap { jobs[$0]?.song }
        failed.removeAll()
        download(songs)
    }

    // MARK: Delegate callbacks

    fileprivate func updateProgress(_ songID: String, _ value: Double) {
        guard tasks[songID] != nil, abs((progress[songID] ?? 0) - value) >= 0.02 || value >= 1 else { return }
        progress[songID] = max(value, 0.01)
    }

    fileprivate func finished(_ songID: String, taskIdentifier: Int, temporaryFile: URL?, error: String?, isRefused: Bool) {
        if let current = tasks[songID], current.taskIdentifier != taskIdentifier {
            if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
            return
        }
        tasks[songID] = nil
        progress[songID] = nil
        settle(songID)
        guard let job = jobs[songID] else {
            if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
            return
        }
        guard let temporaryFile, error == nil else {
            if isRefused, job.isConverted == true {
                onConversionRefused()
                if let source = requestBuilder(job.song), !source.isConverted {
                    download([job.song])
                    return
                }
            }
            if error != "cancelled" { failed.insert(songID) }
            return
        }
        let fileName = "\(SafeFileName.make(songID)).\(job.fileExtension)"
        let destination = paths.downloadFiles.appending(path: fileName)
        do {
            try FileManager.default.createDirectory(at: paths.downloadFiles, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporaryFile, to: destination)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = destination
            try? mutable.setResourceValues(values)
            let bytes = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            index.add(DownloadedSong(song: job.song, fileName: fileName, bytes: bytes))
            jobs[songID] = nil
            failed.remove(songID)
            if let cover = job.song.coverArt { pinArtwork(cover) }
            saveIndex()
            saveJobs()
        } catch {
            failed.insert(songID)
        }
    }

    fileprivate func backgroundEventsFinished() {
        let completion = backgroundCompletion
        backgroundCompletion = nil
        Task { [saveTask] in
            await saveTask?.value
            completion?()
        }
    }

    private func saveIndex() {
        let snapshot = index
        let store = indexStore
        saveTask = Task { [previous = saveTask] in
            await previous?.value
            try? await store.save(snapshot)
        }
    }

    private func saveJobs() {
        let snapshot = jobs
        let store = jobStore
        saveJobsTask = Task { [previous = saveJobsTask] in
            await previous?.value
            try? await store.save(snapshot)
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: DownloadManager?
    private let staging = FileManager.default.temporaryDirectory.appending(path: "backwater-staging")
    private let lock = NSLock()
    private var staged: [Int: URL] = [:]

    init(manager: DownloadManager) {
        self.manager = manager
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        ServerGate.redirected(request, from: response.url)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : max(downloadTask.countOfBytesExpectedToReceive, 1)
        let value = expected > 1 ? Double(totalBytesWritten) / Double(expected) : 0.05
        Task { @MainActor [weak manager] in manager?.updateProgress(id, min(value, 1)) }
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
        let cancelled = (error as? URLError)?.code == .cancelled
        let message = cancelled ? "cancelled" : error?.localizedDescription ?? (file == nil ? String(localized: "The server refused the download.") : nil)
        let isRefused = error == nil && file == nil
        let identifier = task.taskIdentifier
        Task { @MainActor [weak manager] in manager?.finished(id, taskIdentifier: identifier, temporaryFile: file, error: message, isRefused: isRefused) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor [weak manager] in manager?.backgroundEventsFinished() }
    }
}
