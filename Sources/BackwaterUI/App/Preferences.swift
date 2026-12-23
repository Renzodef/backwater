import Foundation
import Observation
import BackwaterKit

public enum AppearanceChoice: String, CaseIterable, Sendable {
    case system
    case light
    case dark
}

public enum LyricsSize: String, CaseIterable, Sendable {
    case small
    case standard
    case large
    case extraLarge
}

public enum CoverCacheLimit: Int, CaseIterable, Sendable {
    case small = 100
    case medium = 250
    case standard = 500
    case large = 1000
    case unlimited = 0

    public var bytes: Int64? { self == .unlimited ? nil : Int64(rawValue) * 1_000_000 }
}

@MainActor
@Observable
public final class Preferences {
    public static let lyricsOffsetRange = -3.0...3.0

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
    public var coverSize: CoverSize { didSet { defaults.set(coverSize.rawValue, forKey: "coverSize") } }
    public var home: HomeLayout { didSet { store(home, "homeLayout") } }
    /// The part of the library that was open last. The app starts there.
    public var libraryKind: LibraryKind { didSet { defaults.set(libraryKind.rawValue, forKey: "libraryKind") } }
    public var downloadFavorites: Bool { didSet { defaults.set(downloadFavorites, forKey: "downloadFavorites") } }
    public var evenVolume: Bool { didSet { defaults.set(evenVolume, forKey: "evenVolume") } }
    public var lyricsSize: LyricsSize { didSet { defaults.set(lyricsSize.rawValue, forKey: "lyricsSize") } }
    /// Seconds. Positive values show the words earlier.
    public var lyricsOffset: Double { didSet { defaults.set(lyricsOffset, forKey: "lyricsOffset") } }
    public var coverLimit: CoverCacheLimit { didSet { defaults.set(coverLimit.rawValue, forKey: "coverLimit") } }
    /// When the server last failed to convert a song. It is asked again after a day.
    public var conversionRefused: Date? { didSet { defaults.set(conversionRefused, forKey: "conversionRefused") } }
    public var lastSync: Date? { didSet { defaults.set(lastSync, forKey: "lastSync") } }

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
        // Before build 6 the only choice was between a list and a grid.
        coverSize = CoverSize(rawValue: defaults.string(forKey: "coverSize") ?? "") ?? (defaults.bool(forKey: "albumsAsList") ? .list : .medium)
        home = Self.load(defaults, "homeLayout") ?? HomeLayout()
        libraryKind = LibraryKind(rawValue: defaults.string(forKey: "libraryKind") ?? "") ?? .albums
        downloadFavorites = defaults.bool(forKey: "downloadFavorites")
        // Before build 7 there was a choice between songs and albums.
        evenVolume = defaults.object(forKey: "evenVolume") as? Bool ?? ["song", "album"].contains(defaults.string(forKey: "leveling"))
        lyricsSize = LyricsSize(rawValue: defaults.string(forKey: "lyricsSize") ?? "") ?? .standard
        lyricsOffset = min(max(defaults.double(forKey: "lyricsOffset"), Self.lyricsOffsetRange.lowerBound), Self.lyricsOffsetRange.upperBound)
        coverLimit = (defaults.object(forKey: "coverLimit") as? Int).flatMap(CoverCacheLimit.init) ?? .standard
        conversionRefused = defaults.object(forKey: "conversionRefused") as? Date
        lastSync = defaults.object(forKey: "lastSync") as? Date
    }

    private func store<Value: Encodable>(_ value: Value, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<Value: Decodable>(_ defaults: UserDefaults, _ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }
}
