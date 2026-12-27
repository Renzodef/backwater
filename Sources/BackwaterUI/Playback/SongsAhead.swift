import BackwaterKit
import Foundation

/// Keeps the next songs of the queue on the device for a while, so the music goes on where there is no signal.
@MainActor
final class SongsAhead {
    static let count = 10
    /// About ten songs without compression. Nothing more is fetched above this.
    static let limit: Int64 = 800_000_000

    /// Where to get a song. Nil when it is on the device already or the server is out of reach.
    var source: (Song) -> DownloadSource? = { _ in nil }
    var onReady: (Song) -> Void = { _ in }

    private let folder: URL
    private let session: URLSession
    private var files: [String: URL]
    private var wanted: [Song] = []
    private var loading: (id: String, task: Task<Void, Never>)?
    private var failures: [String: Int] = [:]
    private var pauseUntil = Date.distantPast

    init(folder: URL) {
        self.folder = folder
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.urlCache = nil
        // Low Data Mode is a wish to spend less, and these songs may never be played.
        configuration.allowsConstrainedNetworkAccess = false
        session = URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        files = Dictionary(found.map { ($0.deletingPathExtension().lastPathComponent, $0) }) { first, _ in first }
    }

    func file(for song: Song) -> URL? {
        // The system may empty the folder when the device runs out of space.
        files[SafeFileName.make(song.id)].flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// Fetches these songs one at a time, in order, and lets go of every other one.
    func keep(_ songs: [Song], besides recent: [Song]) {
        wanted = songs
        let kept = Set((songs + recent).map { SafeFileName.make($0.id) })
        for (name, url) in files where !kept.contains(name) {
            try? FileManager.default.removeItem(at: url)
            files[name] = nil
        }
        if let loading, !songs.contains(where: { $0.id == loading.id }) {
            loading.task.cancel()
            self.loading = nil
        }
        fetchNext()
    }

    /// The connection is back, so there is no reason to wait any longer.
    func connectionReturned() {
        pauseUntil = .distantPast
        fetchNext()
    }

    /// A file that does not play is not used again.
    func discard(_ song: Song) {
        guard let url = files.removeValue(forKey: SafeFileName.make(song.id)) else { return }
        failures[song.id] = 2
        try? FileManager.default.removeItem(at: url)
    }

    func removeAll() {
        loading?.task.cancel()
        loading = nil
        wanted = []
        files = [:]
        failures = [:]
        try? FileManager.default.removeItem(at: folder)
    }

    private var bytes: Int64 {
        files.values.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func fetchNext() {
        guard loading == nil, pauseUntil <= Date(), bytes < Self.limit else { return }
        for song in wanted where file(for: song) == nil && failures[song.id, default: 0] < 2 {
            guard let source = source(song) else { continue }
            loading = (song.id, Task { [weak self] in await self?.fetch(song, from: source) })
            return
        }
    }

    private func fetch(_ song: Song, from source: DownloadSource) async {
        let result = try? await session.download(for: ServerGate.request(for: source.url))
        guard !Task.isCancelled else {
            if let result { try? FileManager.default.removeItem(at: result.0) }
            return
        }
        loading = nil
        guard let (temporary, response) = result else {
            // Out of reach, most likely. The player asks again while the music plays.
            pauseUntil = Date(timeIntervalSinceNow: 20)
            return
        }
        let name = SafeFileName.make(song.id)
        let target = folder.appending(path: "\(name).\(source.fileExtension)")
        do {
            guard response.isMedia else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: temporary, to: target)
            files[name] = target
            onReady(song)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            failures[song.id, default: 0] += 1
        }
        fetchNext()
    }
}
