import Foundation

/// Where Apple's push service reaches this device. It waits on the music server in a bookmark of its own, so that
/// `mcp/backwater_mcp.py` can wake the closed app. The app and that server never write over each other this way.
public struct PushAddress: Equatable, Sendable {
    /// Apple runs one service for the store and TestFlight, and one for apps that were started from Xcode.
    public enum Environment: String, Codable, Sendable {
        case production, development
    }

    /// "iphone" or "ipad".
    public var device: String
    /// Tells two devices of the same kind apart.
    public var tag: String
    public var token: String
    public var environment: Environment

    public init(device: String, tag: String, token: Data, environment: Environment) {
        self.device = device
        self.tag = tag
        self.token = token.map { String(format: "%02x", $0) }.joined()
        self.environment = environment
    }

    private struct Note: Codable {
        enum CodingKeys: String, CodingKey {
            case version = "backwater-push"
            case device, tag, token, environment
        }
        var version = 1
        var device: String
        var tag: String
        var token: String
        var environment: Environment
    }

    /// The version comes first in the alphabet too, and the other side knows the bookmark by it.
    public var comment: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let note = Note(device: device, tag: tag, token: token, environment: environment)
        return (try? encoder.encode(note)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The bookmark that a device left before, maybe with an older token.
    public static func bookmark(of tag: String, in bookmarks: [SongBookmark]) -> SongBookmark? {
        bookmarks.first { (try? JSONDecoder().decode(Note.self, from: Data($0.comment.utf8)))?.tag == tag }
    }
}
