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
    /// What it will take on the device.
    var bytes: Int64?
    /// It began while nobody had the app open, and then the system takes its time.
    var isUnhurried: Bool?
    /// Its place in the line. Nil once it failed.
    var place: Int?
}

public struct DownloadSource: Sendable {
    public var url: URL
    public var fileExtension: String
    /// True when the server has to convert the song first.
    public var isConverted: Bool
    /// What the song will take on the device.
    public var bytes: Int64
}

@MainActor
@Observable
public final class DownloadManager {
    /// Songs that are asked for at the same time. The session cannot see to that: over HTTP/2 every request
    /// goes through one connection, so hundreds would reach the server together.
    static let limit = 6
    /// The same while the app sleeps.
    static let backgroundLimit = 12
    /// While the app sleeps, nobody hands over the next song before all of these are done, and what it hands over
    /// after that has to wait. So the system gets more of them, which begin one after another.
    static let aheadLimit = 48
    /// A song is given up when the connection broke this many times.
    private static let attempts = 3
    private static let longestPause: TimeInterval = 300

    public private(set) var index = DownloadIndex() { didSet { sortedLists = nil } }
    public private(set) var progress: [String: Double] = [:]
    public private(set) var failed: Set<String> = []
    /// What is on its way: the line, album by album. The songs are asked for in this order and shown in it,
    /// so what is loading is always at the top.
    public private(set) var arriving: [Song] = []
    /// How many were asked for since nothing was on its way.
    private var asked = 0
    /// How many bytes the device has too few for everything that is on its way.
    public private(set) var missingSpace: Int64 = 0

    @ObservationIgnored public var requestBuilder: (Song) -> DownloadSource? = { _ in nil }
    /// Called when the server answers a request for a converted song with an error.
    @ObservationIgnored public var onConversionRefused: () -> Void = {}
    /// Called when nothing goes on because the device is full. Only while someone has the app open.
    @ObservationIgnored var onFull: () -> Void = {}
    /// How many bytes of music fit on the device, asked with the number that is wanted.
    @ObservationIgnored var room: (Int64) -> Int64? = DeviceSpace.room
    @ObservationIgnored public var pinArtwork: (String) -> Void = { _ in }
    @ObservationIgnored public var unpinArtwork: (String) -> Void = { _ in }
    @ObservationIgnored public var backgroundCompletion: (() -> Void)?
    @ObservationIgnored var isInBackground: () -> Bool = { false }
    /// False while the app starts and does not know its server yet.
    @ObservationIgnored var isReady: () -> Bool = { true }
    /// What the server says about an album, for songs that arrive without it.
    @ObservationIgnored var album: (String) -> Album? = { _ in nil }
    /// How long the line stands still after a connection broke. Every further time doubles it.
    @ObservationIgnored var firstPause: TimeInterval = 5

    /// The index as lists. Sorting them takes a while and the screens ask often, so they are kept until it changes.
    struct Lists {
        var albums: [Album]
        var artists: [Artist]
        var songs: [Song]
        var songIDs: Set<String>
        var songIDsByAlbum: [String: [String]]
        var albumIDs: Set<String>
        var completeAlbumIDs: Set<String>
        var artistIDs: Set<String>

        init(_ index: DownloadIndex) {
            albums = index.albums
            artists = index.artists
            songs = index.allSongs
            songIDs = Set(index.songs.keys)
            songIDsByAlbum = index.songIDsByAlbum
            albumIDs = Set(albums.map(\.id))
            completeAlbumIDs = index.completeAlbums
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
    /// What the system is working on.
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    /// Tasks that were stopped on purpose. What they still report is of no interest.
    @ObservationIgnored private var dropped: Set<Int> = []
    @ObservationIgnored private var breaks: [String: Int] = [:]
    @ObservationIgnored private var pauses = 0
    @ObservationIgnored private var pauseUntil = Date.distantPast
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    @ObservationIgnored private var hasToldAll = false
    /// The system could not write any more, whatever it says about the space.
    @ObservationIgnored private var isFull = false
    @ObservationIgnored private var hasToldFull = false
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
        var nextPlace = (jobs.values.compactMap(\.place).max() ?? 0) + 1
        let session = makeSession()
        // The older a task, the lower its number.
        let running = await session.allTasks.sorted { $0.taskIdentifier < $1.taskIdentifier }
        for task in running where task.state == .running || task.state == .suspended {
            guard let id = task.taskDescription, let download = task as? URLSessionDownloadTask, tasks[id] == nil else { continue }
            guard jobs[id] != nil else {
                drop(download)
                continue
            }
            // Earlier versions knew no places and handed over everything at once.
            let isTooMuch = jobs[id]?.place == nil && tasks.count >= Self.limit && download.countOfBytesReceived == 0
            if jobs[id]?.place == nil {
                jobs[id]?.place = nextPlace
                nextPlace += 1
            }
            if isTooMuch { drop(download) } else { tasks[id] = download }
        }
        let line = jobs.values.filter { $0.place != nil && !index.contains($0.song.id) }.sorted { ($0.place ?? 0) < ($1.place ?? 0) }.map(\.song)
        for song in line { progress[song.id] = progress[song.id] ?? 0 }
        expectNothing()
        expect(line)
        for (id, job) in jobs where job.place == nil && !index.contains(id) { failed.insert(id) }
    }

    /// Moves to the music of another server. What is still on its way starts again when its own server comes back.
    func open(_ place: AppPaths) async {
        if place != paths {
            dropAll()
            progress = [:]
            expectNothing()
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
        configuration.httpMaximumConnectionsPerHost = Self.limit
        configuration.allowsCellularAccess = true
        let created = URLSession(configuration: configuration, delegate: DownloadDelegate(manager: self), delegateQueue: nil)
        session = created
        return created
    }

    /// What the system works on starts again, because it keeps the rule it was created with.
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
    /// How many the system is working on now.
    var workingCount: Int { tasks.values.count { ($0.earliestBeginDate ?? .distantPast) <= Date() } }
    func taskIdentifier(of songID: String) -> Int? { tasks[songID]?.taskIdentifier }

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

    /// Songs of an album that is in the line already join it there.
    private func expect(_ songs: [Song]) {
        arriving = (arriving + songs).byAlbum().flatMap(\.songs)
        for (place, song) in arriving.enumerated() { jobs[song.id]?.place = place + 1 }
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

    // MARK: Space

    /// What these songs will take, without those that are here or on their way.
    func size(of songs: [Song]) -> Int64 {
        var seen: Set<String> = []
        return songs.reduce(0) { sum, song in
            guard !index.contains(song.id), progress[song.id] == nil, seen.insert(song.id).inserted else { return sum }
            return sum + (requestBuilder(song)?.bytes ?? 0)
        }
    }

    /// Not nil when the device has no room for these songs next to what is on its way already.
    func shortage(for songs: [Song]) -> SpaceShortage? {
        let needed = size(of: songs), line = remaining(arriving)
        guard needed > 0 else { return nil }
        return SpaceShortage(needed: needed, room: room(needed + line), line: line)
    }

    /// What is still to come of songs in the line.
    private func remaining(_ songs: some Sequence<Song>) -> Int64 {
        songs.reduce(0) { sum, song in
            sum + Int64(Double(jobs[song.id]?.bytes ?? song.size ?? 0) * (1 - (progress[song.id] ?? 0)))
        }
    }

    /// Compares the line with the room on the device, and says so once when nothing goes on for that reason.
    private func measure(_ room: Int64?) {
        let missing = max(room.map { remaining(arriving) - $0 } ?? 0, isFull ? remaining(arriving.prefix(1)) : 0, 0)
        if missing != missingSpace { missingSpace = missing }
        guard missing > 0, tasks.isEmpty else { return hasToldFull = false }
        guard !hasToldFull, !isInBackground() else { return }
        hasToldFull = true
        onFull()
    }

    // MARK: Commands

    public func download(_ songs: [Song]) {
        var added: [Song] = []
        for song in songs where !index.contains(song.id) && progress[song.id] == nil {
            guard let source = requestBuilder(song) else {
                failed.insert(song.id)
                continue
            }
            failed.remove(song.id)
            breaks[song.id] = nil
            jobs[song.id] = DownloadJob(song: song, fileExtension: source.fileExtension, isConverted: source.isConverted, bytes: source.bytes)
            progress[song.id] = 0
            added.append(song)
        }
        if !added.isEmpty { expect(added) }
        handOver()
        saveJobs()
    }

    /// Gives the system the songs at the top of the line, but never more than a few that begin together.
    /// Something further down may be loading since the app slept. The top does not wait for it.
    /// A song that does not fit waits, and so does everything after it.
    private func handOver(beforeSleep: Bool = false) {
        let sleeps = beforeSleep || isInBackground()
        let now = Date()
        let room = arriving.isEmpty ? nil : self.room(remaining(arriving))
        defer { measure(room) }
        // Asleep, the app cannot wait for the end of a pause. The system can.
        guard pauseUntil <= now || sleeps else { return }
        var free = room.map { $0 - remaining(arriving.lazy.filter { self.tasks[$0.id] != nil }) }
        var last = max(now, pauseUntil, tasks.values.compactMap(\.earliestBeginDate).max() ?? now)
        for song in arriving.prefix(sleeps ? Self.aheadLimit : Self.limit) where tasks[song.id] == nil {
            guard tasks.count < (sleeps ? Self.aheadLimit : Self.backgroundLimit), let source = requestBuilder(song) else { return }
            if let left = free {
                guard source.bytes <= left else { return }
                free = left - source.bytes
            }
            let id = song.id
            jobs[id]?.bytes = source.bytes
            jobs[id]?.fileExtension = source.fileExtension
            jobs[id]?.isConverted = source.isConverted
            jobs[id]?.isUnhurried = sleeps
            var request = ServerGate.request(for: source.url)
            request.allowsCellularAccess = allowsCellular
            let task = makeSession().downloadTask(with: request)
            task.taskDescription = id
            if tasks.count >= Self.backgroundLimit {
                last += song.downloadPace
                task.earliestBeginDate = last
            } else if pauseUntil > now {
                task.earliestBeginDate = pauseUntil
            }
            tasks[id] = task
            task.resume()
        }
    }

    /// There is no reason to wait any longer.
    func connectionReturned() {
        endPause()
        goOn()
    }

    /// The app is about to leave the screen. What the system gets now need not wait until it suits the system.
    func prepareForSleep() {
        handOver(beforeSleep: true)
        saveJobs()
    }

    func goOn() {
        handOver()
        saveJobs()
        if hasToldAll { endBackgroundWork() }
    }

    /// A server that just broke off gets time to recover.
    private func pause() {
        guard pauseUntil <= Date() else { return }
        let length = min(firstPause * pow(2, Double(pauses)), Self.longestPause)
        pauses += 1
        pauseUntil = Date(timeIntervalSinceNow: length)
        pauseTask?.cancel()
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length + 0.01))
            if !Task.isCancelled { self?.goOn() }
        }
    }

    private func endPause() {
        isFull = false
        pauses = 0
        pauseUntil = .distantPast
        pauseTask?.cancel()
    }

    private func drop(_ task: URLSessionTask) {
        dropped.insert(task.taskIdentifier)
        task.cancel()
    }

    private func dropAll() {
        tasks.values.forEach(drop)
        tasks = [:]
        breaks = [:]
        endPause()
    }

    /// The device is full, so it is no fault of the song.
    private func waitForRoom(_ songID: String) {
        isFull = true
        pause()
        putBack([songID])
    }

    /// They wait again, each at its own place in the line.
    private func putBack(_ ids: [String]) {
        for id in ids {
            if let task = tasks.removeValue(forKey: id) { drop(task) }
            progress[id] = 0
        }
    }

    public func download(album: AlbumDetail) {
        index.pin(album)
        saveIndex()
        if let cover = album.album.coverArt { pinArtwork(cover) }
        download(album.songs)
    }

    /// Only these songs of the album, because they have a star.
    func download(stars songs: [Song], of album: Album) {
        index.choose(stars: Set(songs.map(\.id)), ofAlbum: album.id)
        saveIndex()
        if let cover = album.coverArt { pinArtwork(cover) }
        download(songs)
    }

    public func download(playlist: PlaylistDetail) {
        index.pin(playlist.playlist, songIDs: playlist.songs.map(\.id))
        saveIndex()
        download(playlist.songs)
    }

    public func cancel(songID: String) { cancel(songIDs: [songID]) }

    func cancel(songIDs: [String]) {
        forget(songIDs)
        handOver()
        saveJobs()
    }

    /// The album is no longer wanted as a whole. Songs that have arrived are downloads of their own from now on.
    func cancel(album: Album, songIDs: [String]) {
        index.unpinAlbum(album.id)
        saveIndex()
        cancel(songIDs: songIDs)
    }

    /// Only what is on its way. What failed can still be tried again.
    func cancelAll() {
        forget(arriving.map(\.id))
        handOver()
        saveJobs()
    }

    private func forget(_ songIDs: [String]) {
        let ids = Set(songIDs)
        for id in ids {
            if let task = tasks.removeValue(forKey: id) { drop(task) }
            progress[id] = nil
            jobs[id] = nil
            breaks[id] = nil
            failed.remove(id)
            settle(id, isCancelled: true)
        }
        if index.forgetStars(ids) { saveIndex() }
    }

    public func remove(songIDs: [String]) {
        forget(songIDs)
        for id in songIDs {
            guard let entry = index.remove(songID: id) else { continue }
            try? FileManager.default.removeItem(at: paths.downloadFiles.appending(path: entry.fileName))
            if let cover = entry.song.coverArt, !index.songs.values.contains(where: { $0.song.coverArt == cover }) {
                unpinArtwork(cover)
            }
        }
        index.forgetEmptyAlbums()
        saveIndex()
        // Now there may be room again.
        if isFull { endPause() }
        handOver()
        saveJobs()
    }

    /// Every song that is on the device, on its way or failed.
    var known: [Song] { index.songs.values.map(\.song) + jobs.values.map(\.song) }

    public func remove(album: Album, keeping staying: Set<String> = []) { remove(albums: [album], keeping: staying) }

    func remove(albums: [Album], keeping staying: Set<String> = []) {
        let ids = Set(albums.map(\.id))
        for id in ids { index.unpinAlbum(id) }
        remove(songIDs: known.filter { song in song.albumId.map(ids.contains) == true && !staying.contains(song.id) }.map(\.id))
    }

    public func remove(playlist: PlaylistDetail, keeping staying: Set<String> = []) {
        index.unpinPlaylist(playlist.playlist.id)
        remove(songIDs: playlist.songs.map(\.id).filter { !staying.contains($0) })
    }

    func removeAll(keeping staying: Set<String>) {
        index.unpinAll()
        remove(songIDs: known.map(\.id).filter { !staying.contains($0) })
    }

    /// Applies the changes that the list of favorites asks for and returns what is left to download.
    func apply(_ starred: Starred, to favorites: inout FavoriteDownloads, removing: Bool) -> FavoriteDownloads.Plan {
        let plan = favorites.plan(for: starred, index: index, removing: removing)
        if !plan.removedSongs.isEmpty { remove(songIDs: plan.removedSongs) }
        return plan
    }

    /// Removes what the hearts have brought.
    func withdraw(_ favorites: inout FavoriteDownloads) {
        remove(songIDs: favorites.withdraw(from: index))
    }

    /// True when the song is neither on the device nor waiting to be downloaded.
    func isUnknown(_ song: Song) -> Bool {
        !index.contains(song.id) && jobs[song.id] == nil
    }

    /// Starts every unfinished download again, because its address or password changed.
    func restart() {
        let known = Set(arriving.map(\.id))
        let songs = arriving + jobs.values.map(\.song).filter { !known.contains($0.id) }
        dropAll()
        progress.removeAll()
        expectNothing()
        download(songs)
    }

    /// Whatever was handed over for the background begins late, or waits until it suits the system, for example for
    /// a charger. Once someone has the app open it need not, unless the first bytes are there already.
    func hurry() {
        let idle = arriving.filter {
            jobs[$0.id]?.isUnhurried == true && progress[$0.id] == 0 && tasks[$0.id]?.countOfBytesReceived == 0
        }
        if let first = idle.first, requestBuilder(first) != nil { putBack(idle.map(\.id)) }
        connectionReturned()
    }

    /// Songs that came on their own learn whose album they belong to. Without that it would be listed under another artist.
    private func describeUnknownAlbums() {
        let albums = index.unknownAlbums.compactMap(album)
        if !albums.isEmpty { describe(albums) }
    }

    /// Offline an album has the same name and the same artist as with a connection, also when they were corrected since.
    func describe(_ albums: [Album]) {
        var updated = index
        guard updated.describe(albums) else { return }
        index = updated
        saveIndex()
    }

    /// The songs of an album came from the server.
    func learn(_ detail: AlbumDetail) {
        var updated = index
        guard updated.learn(detail) else { return }
        index = updated
        saveIndex()
    }

    func adoptTags(from songs: [Song]) {
        guard songs.contains(where: { index.contains($0.id) }) else { return }
        var updated = index
        guard updated.adoptTags(from: songs) else { return }
        index = updated
        saveIndex()
    }

    public func removeAll() {
        dropAll()
        for cover in index.coverIDs { unpinArtwork(cover) }
        index.removeAll()
        failed.removeAll()
        jobs.removeAll()
        progress.removeAll()
        expectNothing()
        try? FileManager.default.removeItem(at: paths.downloadFiles)
        handOver()
        saveIndex()
        saveJobs()
    }

    public func retryFailed() {
        let songs = failedSongs
        failed.removeAll()
        download(songs)
    }

    /// Asks for the files that took the place of those that failed.
    func renewFailed(_ successors: [(old: Song, new: Song)]) {
        let successors = successors.filter { failed.contains($0.old.id) }
        guard !successors.isEmpty else { return }
        for (old, new) in successors { index.renewStar(old.id, as: new.id) }
        forget(successors.map(\.old.id))
        saveIndex()
        download(successors.map(\.new))
    }

    // MARK: Delegate callbacks

    fileprivate func updateProgress(_ songID: String, _ value: Double) {
        guard tasks[songID] != nil, abs((progress[songID] ?? 0) - value) >= 0.02 || value >= 1 else { return }
        progress[songID] = max(value, 0.01)
    }

    func finished(_ songID: String, taskIdentifier: Int, temporaryFile: URL?, error: String?, isRefused: Bool, isFull: Bool) {
        let isDropped = dropped.remove(taskIdentifier) != nil
        guard !isDropped, let job = jobs[songID] else {
            if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
            return
        }
        if let current = tasks.removeValue(forKey: songID), current.taskIdentifier != taskIdentifier {
            // An earlier task was done while the app slept, so the song need not come twice.
            guard temporaryFile != nil else {
                tasks[songID] = current
                return
            }
            drop(current)
        }
        // While the system still tells what happened, the next in line may be done already.
        defer { if backgroundCompletion == nil { goOn() } }
        guard let temporaryFile, error == nil else {
            if isFull { return waitForRoom(songID) }
            if isRefused, job.isConverted == true {
                onConversionRefused()
                if let source = requestBuilder(job.song), !source.isConverted {
                    putBack([songID])
                    return
                }
            }
            if !isRefused {
                breaks[songID, default: 0] += 1
                pause()
                if breaks[songID, default: 0] < Self.attempts {
                    putBack([songID])
                    return
                }
            }
            giveUp(songID)
            return
        }
        endPause()
        breaks[songID] = nil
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
            describeUnknownAlbums()
            jobs[songID] = nil
            failed.remove(songID)
            progress[songID] = nil
            settle(songID)
            if let cover = job.song.coverArt { pinArtwork(cover) }
            saveIndex()
        } catch {
            try? FileManager.default.removeItem(at: temporaryFile)
            if DeviceSpace.isFull(error) { waitForRoom(songID) } else { giveUp(songID) }
        }
    }

    private func giveUp(_ songID: String) {
        jobs[songID]?.place = nil
        breaks[songID] = nil
        progress[songID] = nil
        settle(songID)
        failed.insert(songID)
    }

    /// The app was woken because everything it had handed over is done. It hands over more before it sleeps again.
    fileprivate func backgroundEventsFinished() {
        hasToldAll = true
        if isReady() { goOn() }
    }

    private func endBackgroundWork() {
        hasToldAll = false
        let completion = backgroundCompletion
        backgroundCompletion = nil
        Task { [saveTask, saveJobsTask] in
            await saveTask?.value
            await saveJobsTask?.value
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
    private var staged: [Int: Result<URL, any Error>] = [:]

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
        let result = Result {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let target = staging.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: target)
            return target
        }
        lock.withLock { staged[downloadTask.taskIdentifier] = result }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        let result = lock.withLock { staged.removeValue(forKey: task.taskIdentifier) }
        var file: URL?, error = error
        do { file = try result?.get() } catch let problem { error = error ?? problem }
        let cancelled = (error as? URLError)?.code == .cancelled
        let message = cancelled ? "cancelled" : error?.localizedDescription ?? (file == nil ? String(localized: "The server refused the download.") : nil)
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        // Too many requests, or a gate in front of a server that is down. Neither says anything about the song.
        let isBusy = status == 429 || status > 500
        let isRefused = error == nil && file == nil && !isBusy
        let isFull = error.map(DeviceSpace.isFull) ?? false
        let identifier = task.taskIdentifier
        Task { @MainActor [weak manager, file] in
            manager?.finished(id, taskIdentifier: identifier, temporaryFile: file, error: message, isRefused: isRefused, isFull: isFull)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor [weak manager] in manager?.backgroundEventsFinished() }
    }
}
