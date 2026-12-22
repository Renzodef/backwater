import Foundation
import BackwaterKit
import Security

public struct AppPaths: Sendable {
    public var support: URL
    public var caches: URL

    public init(support: URL, caches: URL) {
        self.support = support
        self.caches = caches
    }

    public static var standard: AppPaths {
        let manager = FileManager.default
        let support = (try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? manager.temporaryDirectory
        let caches = (try? manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? manager.temporaryDirectory
        return AppPaths(support: support.appending(path: "Backwater"), caches: caches.appending(path: "Backwater"))
    }

    public static func temporary() -> AppPaths {
        let root = FileManager.default.temporaryDirectory.appending(path: "backwater-\(UUID().uuidString)")
        return AppPaths(support: root.appending(path: "support"), caches: root.appending(path: "caches"))
    }

    var profile: URL { support.appending(path: "profile.json") }
    var queue: URL { support.appending(path: "queue.json") }
    var pendingActions: URL { support.appending(path: "pending-actions.json") }
    var downloadIndex: URL { support.appending(path: "downloads/index.json") }
    var downloadJobs: URL { support.appending(path: "downloads/jobs.json") }
    var favoriteDownloads: URL { support.appending(path: "downloads/favorites.json") }
    var downloadFiles: URL { support.appending(path: "downloads/files") }
    var pinnedArtwork: URL { support.appending(path: "downloads/artwork") }
    var pinnedLyrics: URL { support.appending(path: "downloads/lyrics") }
    var apiCache: URL { caches.appending(path: "api") }
    var artworkCache: URL { caches.appending(path: "artwork") }
}

public protocol SecretStore: Sendable {
    func read(account: String) -> Data?
    func write(_ data: Data, account: String)
    func delete(account: String)
}

public struct KeychainSecretStore: SecretStore {
    private let service = "app.backwater.credentials"

    public init() {}

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read(account: String) -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    public func write(_ data: Data, account: String) {
        SecItemDelete(query(account) as CFDictionary)
        var request = query(account)
        request[kSecValueData as String] = data
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(request as CFDictionary, nil)
    }

    public func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    public init() {}

    public func read(account: String) -> Data? { lock.withLock { values[account] } }
    public func write(_ data: Data, account: String) { lock.withLock { values[account] = data } }
    public func delete(account: String) { lock.withLock { values[account] = nil } }
}

enum SafeFileName {
    static func make(_ id: String) -> String {
        let safe = id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        let hash = id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return "\(safe.suffix(64))-\(String(hash, radix: 36))"
    }
}
