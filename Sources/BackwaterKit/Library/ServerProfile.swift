import Foundation

public struct ServerProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var remoteURL: URL?
    public var localURL: URL?
    public var username: String
    /// Where its music and its queue are kept on this device. The first server has no folder of its own.
    public var folder: String?

    public init(id: UUID = UUID(), remoteURL: URL?, localURL: URL?, username: String) {
        self.id = id
        self.remoteURL = remoteURL
        self.localURL = localURL
        self.username = username
    }

    public var candidates: [URL] {
        [localURL, remoteURL].compactMap { $0 }
    }

    public var displayHost: String {
        (remoteURL ?? localURL)?.host ?? ""
    }
}

public enum PendingAction: Codable, Hashable, Sendable {
    case star(StarTarget, Bool)
    case scrobble(songID: String, at: Date)
}

public struct PendingActions: Codable, Equatable, Sendable {
    public private(set) var items: [PendingAction] = []

    public init() {}

    public var isEmpty: Bool { items.isEmpty }

    public var hasStars: Bool {
        items.contains {
            if case .star = $0 { return true }
            return false
        }
    }

    public mutating func add(_ action: PendingAction) {
        if case .star(let target, _) = action {
            items.removeAll {
                if case .star(let other, _) = $0 { return other == target }
                return false
            }
        }
        items.append(action)
    }

    public mutating func removeFirst() -> PendingAction? {
        items.isEmpty ? nil : items.removeFirst()
    }
}

public actor DiskCache {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    private func url(for key: String) -> URL {
        let safe = key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return directory.appending(path: String(safe.suffix(120)) + "-" + String(key.hashValueStable, radix: 36))
    }

    public func data(for key: String) -> Data? {
        try? Data(contentsOf: url(for: key))
    }

    public func store(_ data: Data, for key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(for: key), options: .atomic)
    }

    public func value<Value: Decodable>(_ type: Value.Type, for key: String) -> Value? {
        guard let data = data(for: key) else { return nil }
        return try? BackwaterCoding.decoder().decode(type, from: data)
    }

    public func store<Value: Encodable>(_ value: Value, for key: String) {
        guard let data = try? BackwaterCoding.encoder().encode(value) else { return }
        store(data, for: key)
    }

    public func remove(_ key: String) {
        try? FileManager.default.removeItem(at: url(for: key))
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    public func size() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

extension String {
    var hashValueStable: UInt64 {
        utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}

public enum Formatting {
    public static func duration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        duration(Int(max(0, seconds.isFinite ? seconds : 0)))
    }
}
