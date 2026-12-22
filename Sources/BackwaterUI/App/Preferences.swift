import Foundation
import Observation
import BackwaterKit

public enum AppearanceChoice: String, CaseIterable, Sendable {
    case system
    case light
    case dark
}

@MainActor
@Observable
public final class Preferences {
    private let defaults: UserDefaults

    public var streamQuality: StreamQuality { didSet { defaults.set(streamQuality.rawValue, forKey: "streamQuality") } }
    public var cellularQuality: StreamQuality { didSet { defaults.set(cellularQuality.rawValue, forKey: "cellularQuality") } }
    public var downloadQuality: StreamQuality { didSet { defaults.set(downloadQuality.rawValue, forKey: "downloadQuality") } }
    public var downloadOverCellular: Bool { didSet { defaults.set(downloadOverCellular, forKey: "downloadOverCellular") } }
    public var offlineMode: Bool { didSet { defaults.set(offlineMode, forKey: "offlineMode") } }
    public var appearance: AppearanceChoice { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    public var scrobble: Bool { didSet { defaults.set(scrobble, forKey: "scrobble") } }
    public var albumSort: SortChoice<AlbumSortKey> { didSet { store(albumSort, "albumSort") } }
    public var artistSort: SortChoice<ArtistSortKey> { didSet { store(artistSort, "artistSort") } }
    public var songSort: SortChoice<SongSortKey> { didSet { store(songSort, "songSort") } }
    public var albumsAsList: Bool { didSet { defaults.set(albumsAsList, forKey: "albumsAsList") } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        streamQuality = StreamQuality(rawValue: defaults.string(forKey: "streamQuality") ?? "") ?? .original
        cellularQuality = StreamQuality(rawValue: defaults.string(forKey: "cellularQuality") ?? "") ?? .high
        downloadQuality = StreamQuality(rawValue: defaults.string(forKey: "downloadQuality") ?? "") ?? .original
        downloadOverCellular = defaults.bool(forKey: "downloadOverCellular")
        offlineMode = defaults.bool(forKey: "offlineMode")
        appearance = AppearanceChoice(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        scrobble = defaults.object(forKey: "scrobble") as? Bool ?? true
        albumSort = Self.load(defaults, "albumSort") ?? SortChoice(key: .dateAdded, ascending: false)
        artistSort = Self.load(defaults, "artistSort") ?? SortChoice(key: .name, ascending: true)
        songSort = Self.load(defaults, "songSort") ?? SortChoice(key: .dateAdded, ascending: false)
        albumsAsList = defaults.bool(forKey: "albumsAsList")
    }

    private func store<Value: Encodable>(_ value: Value, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<Value: Decodable>(_ defaults: UserDefaults, _ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }
}
