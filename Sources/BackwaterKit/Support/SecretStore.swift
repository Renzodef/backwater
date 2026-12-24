import Foundation
import Security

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

public enum SafeFileName {
    public static func make(_ id: String) -> String {
        let safe = id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        let hash = id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return "\(safe.suffix(64))-\(String(hash, radix: 36))"
    }
}

extension URLResponse {
    /// False for an error, which a Subsonic server sends as text with a status that says all is well.
    public var isMedia: Bool {
        guard let response = self as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { return false }
        let type = response.value(forHTTPHeaderField: "Content-Type") ?? ""
        return !type.contains("json") && !type.contains("xml")
    }
}
