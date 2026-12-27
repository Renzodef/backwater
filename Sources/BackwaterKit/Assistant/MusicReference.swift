/// Names something in the library outside the app, for an assistant or a shortcut: "album:ID" for example.
public enum MusicReference: Hashable, Sendable, LosslessStringConvertible {
    case song(String), album(String), artist(String), playlist(String), favorites

    public init?(_ description: String) {
        if description == "favorites" {
            self = .favorites
            return
        }
        let parts = description.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "song": self = .song(parts[1])
        case "album": self = .album(parts[1])
        case "artist": self = .artist(parts[1])
        case "playlist": self = .playlist(parts[1])
        default: return nil
        }
    }

    public var description: String {
        switch self {
        case .song(let id): "song:" + id
        case .album(let id): "album:" + id
        case .artist(let id): "artist:" + id
        case .playlist(let id): "playlist:" + id
        case .favorites: "favorites"
        }
    }
}
