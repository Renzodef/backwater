import Foundation

/// Something that an assistant wants this device to do. `mcp/backwater_mcp.py` writes these.
public struct AssistantRequest: Equatable, Sendable {
    public enum Place: String, Sendable {
        case now, next, last
    }

    public enum Action: Equatable, Sendable {
        case play(Place, shuffled: Bool)
        case download
        /// Playlists or favorites were changed on the server.
        case refresh
    }

    public var id: String
    public var date: Date
    public var action: Action
    public var music: [MusicReference]
    /// "iphone", "ipad" or "mac". Nil is for every device.
    public var device: String?
    /// The name of the assistant.
    public var sender: String?

    public init(id: String, date: Date, action: Action, music: [MusicReference] = [], device: String? = nil, sender: String? = nil) {
        self.id = id
        self.date = date
        self.action = action
        self.music = music
        self.device = device
        self.sender = sender
    }
}

extension AssistantRequest: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, at, music, when, shuffle, device
        case action = "do"
        case sender = "from"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let name = try values.decode(String.self, forKey: .action)
        let action: Action
        switch name {
        case "play":
            let place = try values.decodeIfPresent(String.self, forKey: .when) ?? Place.now.rawValue
            guard let place = Place(rawValue: place) else { throw DecodingError.dataCorruptedError(forKey: .when, in: values, debugDescription: place) }
            action = .play(place, shuffled: try values.decodeIfPresent(Bool.self, forKey: .shuffle) ?? false)
        case "download": action = .download
        case "refresh": action = .refresh
        default: throw DecodingError.dataCorruptedError(forKey: .action, in: values, debugDescription: name)
        }
        let music = try values.decodeIfPresent([String].self, forKey: .music)?.compactMap(MusicReference.init) ?? []
        guard action == .refresh || !music.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .music, in: values, debugDescription: "empty") }
        self.init(id: try values.decode(String.self, forKey: .id), date: Date(timeIntervalSince1970: try values.decode(Double.self, forKey: .at)),
                  action: action, music: music, device: try values.decodeIfPresent(String.self, forKey: .device),
                  sender: try values.decodeIfPresent(String.self, forKey: .sender))
    }
}

/// Requests wait in the comment of a bookmark. The server keeps it for one account only, and music apps do not show it.
public enum AssistantBox {
    /// Music that was asked for this recently starts by itself. Later it is only offered, so nobody is surprised by it.
    public static let startsWithin: TimeInterval = 120
    public static let offeredWithin: TimeInterval = 86_400

    private struct Contents: Decodable {
        var requests: [Entry]
    }

    /// A newer server may know requests that this version does not.
    private struct Entry: Decodable {
        var request: AssistantRequest?

        init(from decoder: Decoder) { request = try? AssistantRequest(from: decoder) }
    }

    /// Nil when no assistant has been here, so there is no reason to look often.
    public static func requests(in comments: [String]) -> [AssistantRequest]? {
        let boxes = comments.filter { $0.hasPrefix(#"{"backwater""#) }
        guard !boxes.isEmpty else { return nil }
        return boxes.flatMap { (try? JSONDecoder().decode(Contents.self, from: Data($0.utf8)))?.requests.compactMap(\.request) ?? [] }
    }

    /// What is left to do on a device, oldest first. A wish to hear something now makes the earlier ones pointless.
    public static func open(_ requests: [AssistantRequest], handled: Set<String>, device: String, now: Date = Date()) -> [AssistantRequest] {
        let mine = requests.filter { !handled.contains($0.id) && ($0.device == nil || $0.device == device) }
        let last = mine.lastIndex { if case .play(.now, _) = $0.action { true } else { false } }
        return mine.enumerated().compactMap { index, request in
            guard case .play = request.action else { return request }
            guard now.timeIntervalSince(request.date) < offeredWithin, index >= last ?? 0 else { return nil }
            return request
        }
    }
}
