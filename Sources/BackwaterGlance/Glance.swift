import Foundation
import Security

/// What the widget shows: the song that plays, or the one that would go on.
public struct Glance: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String
    public var isPlaying: Bool
    /// Red, green and blue of the page behind the cover, at the top and at the bottom.
    public var colors: [[Double]]

    public init(title: String, artist: String, isPlaying: Bool, colors: [[Double]] = []) {
        self.title = title
        self.artist = artist
        self.isPlaying = isPlaying
        self.colors = colors
    }
}

/// Hands the glance from the app to its widget. They share a group in the keychain, which works with any developer
/// account as it is, while a shared folder has to be registered with Apple under a name that only one team can own.
public enum GlanceStore {
    private static let service = "app.backwater.glance"
    private static let group = Bundle.main.object(forInfoDictionaryKey: "BackwaterSharedGroup") as? String

    public static func read() -> (glance: Glance, cover: Data?)? {
        guard let data = item("glance"), let glance = try? JSONDecoder().decode(Glance.self, from: data) else { return nil }
        return (glance, item("cover"))
    }

    public static func write(_ glance: Glance) {
        if let data = try? JSONEncoder().encode(glance) { set(data, "glance") }
    }

    public static func write(cover: Data?) {
        set(cover, "cover")
    }

    public static func clear() {
        set(nil, "glance")
        set(nil, "cover")
    }

    private static func query(_ account: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        if let group, !group.isEmpty { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    private static func item(_ account: String) -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        return SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    private static func set(_ data: Data?, _ account: String) {
        guard let data else {
            SecItemDelete(query(account) as CFDictionary)
            return
        }
        let values = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as [String: Any]
        if SecItemUpdate(query(account) as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(account).merging(values) { $1 } as CFDictionary, nil)
        }
    }
}

public enum PlaybackAction: String, Codable, Sendable {
    case toggle
    case next
    case previous
}

/// Buttons outside the app are defined for the widget too, but they always run in the app, which says here what they do.
@MainActor
public enum PlaybackActions {
    public static var perform: ((PlaybackAction) async -> Void)?
}
