import BackwaterKit
import Foundation

/// The file of a song, on the device or still on its way.
protocol SongBytes: AnyObject, Sendable {
    /// Waits for bytes that are not there yet. Fewer than asked means the file ends, nil that it cannot be read.
    /// A read of an earlier turn ends at once.
    func read(at position: Int64, count: Int, into buffer: UnsafeMutableRawPointer, turn: Int) -> Int?
    var turn: Int { get }
    func interrupt(turn: Int)
    func cancel()
    var size: Int64 { get }
    /// How far the file is there without a hole, from its start.
    var front: Int64 { get }
    var isComplete: Bool { get }
    /// True when a later part can be fetched without everything before it.
    var hasParts: Bool { get }
}

final class StoredSong: SongBytes, @unchecked Sendable {
    private let descriptor: Int32
    let size: Int64
    let turn = 0
    // Nothing here waits, so there is nothing to interrupt.
    func interrupt(turn: Int) {}
    var front: Int64 { size }
    let isComplete = true
    let hasParts = true

    init?(_ url: URL) {
        descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        size = Int64(lseek(descriptor, 0, SEEK_END))
    }

    deinit { close(descriptor) }

    func read(at position: Int64, count: Int, into buffer: UnsafeMutableRawPointer, turn: Int) -> Int? {
        let read = pread(descriptor, buffer, count, off_t(position))
        return read < 0 ? nil : read
    }

    func cancel() {}
}

/// Fetches a song into a file without a name, from the start or from where it is needed first.
/// The whole song comes as fast as it can, so a tunnel a minute later is not heard.
final class StreamedSong: NSObject, SongBytes, URLSessionDataDelegate, @unchecked Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }()

    /// Bytes to wait for on the open connection before asking for a later part directly.
    private static let patience: Int64 = 300_000
    /// Stands for a size that the server does not tell.
    private static let unknownSize: Int64 = 1 << 32

    private let url: URL
    private let descriptor: Int32
    private let condition = NSCondition()
    private var available = IndexSet()
    private var task: URLSessionDataTask?
    private var place: Int64 = 0
    private var receivedSomething = false
    private var total: Int64?
    private var acceptsRanges = false
    private var hasFailed = false
    private var isCancelled = false
    private var currentTurn = 0

    init?(_ url: URL) {
        self.url = url
        let file = FileManager.default.temporaryDirectory.appending(path: "stream-\(UUID().uuidString)")
        descriptor = open(file.path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return nil }
        // Without a name it is gone as soon as nobody reads it, even when the app is stopped.
        unlink(file.path)
        super.init()
    }

    deinit { close(descriptor) }

    var turn: Int { condition.withLock { currentTurn } }
    var size: Int64 { condition.withLock { total ?? Self.unknownSize } }
    var front: Int64 { condition.withLock { end(from: 0) } }
    var isComplete: Bool { condition.withLock { total.map { end(from: 0) >= $0 } ?? false } }

    var hasParts: Bool { condition.withLock { acceptsRanges && total != nil } }

    func interrupt(turn: Int) {
        condition.withLock {
            currentTurn = turn
            condition.broadcast()
        }
    }

    func cancel() {
        condition.withLock {
            isCancelled = true
            task?.cancel()
            task = nil
            condition.broadcast()
        }
    }

    func read(at position: Int64, count: Int, into buffer: UnsafeMutableRawPointer, turn: Int) -> Int? {
        condition.lock()
        defer { condition.unlock() }
        var attempts = 0
        while true {
            guard !isCancelled, turn == currentTurn else { return nil }
            let end = end(from: position)
            let wanted = min(position + Int64(count), total ?? .max)
            if end >= wanted {
                guard wanted > position else { return 0 }
                let read = pread(descriptor, buffer, Int(wanted - position), off_t(position))
                return read < 0 ? nil : read
            }
            if task == nil {
                // A song that has begun is worth a few more tries, because the phone may be changing from one network to another.
                if receivedSomething { attempts = 0 }
                if hasFailed, attempts > (available.isEmpty ? 0 : 2) || !available.isEmpty && !acceptsRanges { return nil }
                if attempts > 0 { condition.wait(until: Date(timeIntervalSinceNow: Double(attempts) * 0.4)) }
                guard !isCancelled, turn == currentTurn else { return nil }
                attempts += 1
                connect(at: acceptsRanges ? end : 0)
            } else if acceptsRanges, end < place || end > place + Self.patience {
                task?.cancel()
                connect(at: end)
            }
            condition.wait()
        }
    }

    /// The first byte from here on that is missing.
    private func end(from position: Int64) -> Int64 {
        guard let range = available.rangeView(of: Int(position)..<Int(position) + 1).first else { return position }
        return Int64(available.rangeView.first { $0.contains(range.lowerBound) }?.upperBound ?? Int(position))
    }

    private func connect(at position: Int64) {
        var request = ServerGate.request(for: url)
        if position > 0 { request.setValue("bytes=\(position)-", forHTTPHeaderField: "Range") }
        place = position
        hasFailed = false
        receivedSomething = false
        let task = Self.session.dataTask(with: request)
        task.delegate = self
        self.task = task
        task.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        condition.withLock {
            guard dataTask === task else { return .cancel }
            guard response.isMedia, let response = response as? HTTPURLResponse else {
                hasFailed = true
                task = nil
                acceptsRanges = false
                condition.broadcast()
                return .cancel
            }
            if response.statusCode == 206 {
                acceptsRanges = true
                if let size = response.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int64($0) }) { total = size }
            } else {
                // The server starts from the beginning, whatever was asked.
                acceptsRanges = response.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes"
                place = 0
                if response.expectedContentLength > 0 { total = response.expectedContentLength }
            }
            condition.broadcast()
            return .allow
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        condition.withLock {
            guard dataTask === task else { return }
            for part in data.regions {
                var written = 0
                while written < part.count {
                    let count = part[(part.startIndex + written)...].withUnsafeBytes { pwrite(descriptor, $0.baseAddress, $0.count, off_t(place) + off_t(written)) }
                    guard count > 0 else {
                        // No space left on the device, most likely.
                        hasFailed = true
                        task?.cancel()
                        task = nil
                        condition.broadcast()
                        return
                    }
                    written += count
                }
                available.insert(integersIn: Int(place)..<Int(place) + part.count)
                place += Int64(part.count)
            }
            receivedSomething = true
            condition.broadcast()
        }
    }

    func urlSession(_ session: URLSession, task finished: URLSessionTask, didCompleteWithError error: Error?) {
        condition.withLock {
            guard finished === task else { return }
            task = nil
            if error != nil { hasFailed = true } else { total = max(place, Int64(available.last.map { $0 + 1 } ?? 0)) }
            condition.broadcast()
            // A part in the middle came first, so what is before it is still missing.
            if error == nil, let total, end(from: 0) < total, acceptsRanges { connect(at: end(from: 0)) }
        }
    }
}
