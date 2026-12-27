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

@MainActor
@Observable
public final class Preferences {
    static let lyricsOffsetRange = -10.0...10.0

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
    public var playlistSort: SortChoice<PlaylistSortKey> { didSet { store(playlistSort, "playlistSort") } }
    /// By playlist id. A playlist in its own order is not kept.
    private var playlistOrders: [String: SortChoice<SongSortKey>] { didSet { store(playlistOrders, "playlistOrders") } }
    public var coverSize: CoverSize { didSet { defaults.set(coverSize.rawValue, forKey: "coverSize") } }
    /// The part of the library that was open last. The app starts there.
    public var libraryKind: LibraryKind { didSet { defaults.set(libraryKind.rawValue, forKey: "libraryKind") } }
    public var downloadFavorites: Bool { didSet { defaults.set(downloadFavorites, forKey: "downloadFavorites") } }
    var equalizer: Equalizer { didSet { store(equalizer, "equalizer") } }
    public var evenVolume: Bool { didSet { defaults.set(evenVolume, forKey: "evenVolume") } }
    /// Whether similar music follows when the queue ends.
    public var keepsPlaying: Bool { didSet { defaults.set(keepsPlaying, forKey: "keepsPlaying") } }
    /// Off until someone asks for it, because opening an album is enough for it to talk to a service other than the server.
    public var popularSongs: Bool { didSet { defaults.set(popularSongs, forKey: "popularSongs") } }
    /// Whether the pages of artists and albums lead to that site.
    public var rateYourMusic: Bool { didSet { defaults.set(rateYourMusic, forKey: "rateYourMusic") } }
    public var lyricsSize: LyricsSize { didSet { defaults.set(lyricsSize.rawValue, forKey: "lyricsSize") } }
    /// Seconds by song id, for songs whose words do not fit the recording. Positive values show the words earlier.
    private var lyricsOffsets: [String: Double] { didSet { defaults.set(lyricsOffsets, forKey: "lyricsOffsets") } }
    /// Whether the server can convert music. Nil until it has been asked.
    public var serverConverts: Bool? { didSet { defaults.set(serverConverts, forKey: "serverConverts") } }
    public var conversionChecked: Date? { didSet { defaults.set(conversionChecked, forKey: "conversionChecked") } }
    /// When the music that was offered from another device and not wanted had been saved.
    var dismissedQueue: Date? { didSet { defaults.set(dismissedQueue, forKey: "dismissedQueue") } }
    /// The last account that was signed out here, so that the watch lets go of it too.
    var signedOutAccount: UUID? { didSet { defaults.set(signedOutAccount?.uuidString, forKey: "signedOutAccount") } }
    /// Tells this device from another one of the same kind. It says nothing else about it.
    let deviceTag: String
    /// Requests of assistants that were dealt with here and are still on the server.
    var handledRequests: Set<String> { didSet { if handledRequests != oldValue { defaults.set(handledRequests.sorted(), forKey: "handledRequests") } } }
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
        playlistSort = Self.load(defaults, "playlistSort") ?? SortChoice(key: .name, ascending: true)
        playlistOrders = Self.load(defaults, "playlistOrders") ?? [:]
        // Before build 6 the only choice was between a list and a grid.
        coverSize = CoverSize(rawValue: defaults.string(forKey: "coverSize") ?? "") ?? (defaults.bool(forKey: "albumsAsList") ? .list : .medium)
        libraryKind = LibraryKind(rawValue: defaults.string(forKey: "libraryKind") ?? "") ?? .albums
        downloadFavorites = defaults.bool(forKey: "downloadFavorites")
        // Before build 7 there was a choice between songs and albums.
        evenVolume = defaults.object(forKey: "evenVolume") as? Bool ?? ["song", "album"].contains(defaults.string(forKey: "leveling"))
        keepsPlaying = defaults.object(forKey: "keepsPlaying") as? Bool ?? true
        equalizer = Self.load(defaults, "equalizer") ?? Equalizer()
        popularSongs = defaults.bool(forKey: "popularSongs")
        rateYourMusic = defaults.object(forKey: "rateYourMusic") as? Bool ?? true
        lyricsSize = LyricsSize(rawValue: defaults.string(forKey: "lyricsSize") ?? "") ?? .standard
        lyricsOffsets = defaults.dictionary(forKey: "lyricsOffsets") as? [String: Double] ?? [:]
        // Before build 8 only a refusal was kept.
        serverConverts = defaults.object(forKey: "serverConverts") as? Bool ?? (defaults.object(forKey: "conversionRefused") == nil ? nil : false)
        conversionChecked = defaults.object(forKey: "conversionChecked") as? Date
        lastSync = defaults.object(forKey: "lastSync") as? Date
        dismissedQueue = defaults.object(forKey: "dismissedQueue") as? Date
        signedOutAccount = defaults.string(forKey: "signedOutAccount").flatMap(UUID.init)
        handledRequests = Set(defaults.stringArray(forKey: "handledRequests") ?? [])
        deviceTag = defaults.string(forKey: "deviceTag") ?? String(format: "%04X", Int.random(in: 0...0xFFFF))
        defaults.set(deviceTag, forKey: "deviceTag")
        // Until build 7 the rows above the library were arranged by hand.
        defaults.removeObject(forKey: "homeLayout")
        // Until build 47 the space for covers was a choice.
        defaults.removeObject(forKey: "coverLimit")
        // Until build 25 one correction moved the words of every song.
        defaults.removeObject(forKey: "lyricsOffset")
    }

    public func lyricsOffset(for song: Song) -> Double { lyricsOffsets[song.id] ?? 0 }

    /// In tenths of a second. Songs in time are not kept.
    func setLyricsOffset(_ seconds: Double, for song: Song) {
        let range = Self.lyricsOffsetRange
        let offset = (min(max(seconds, range.lowerBound), range.upperBound) * 10).rounded() / 10
        lyricsOffsets[song.id] = offset == 0 ? nil : offset
    }

    func order(of playlist: Playlist) -> SortChoice<SongSortKey> { playlistOrders[playlist.id] ?? playlist.ownOrder }

    func setOrder(_ order: SortChoice<SongSortKey>, of playlist: Playlist) {
        playlistOrders[playlist.id] = order == playlist.ownOrder ? nil : order
    }

    /// What was chosen for a song or a playlist of the account.
    func forgetChoices() {
        lyricsOffsets = [:]
        playlistOrders = [:]
    }

    /// What holds for one server and means nothing to another.
    private struct ServerChoices: Codable {
        var lyricsOffsets: [String: Double] = [:]
        var playlistOrders: [String: SortChoice<SongSortKey>] = [:]
        var downloadFavorites = false
        var lastSync: Date?
        var serverConverts: Bool?
        var conversionChecked: Date?
        var dismissedQueue: Date?
        var handledRequests: Set<String>?
    }

    private static func key(for server: UUID) -> String { "server.\(server.uuidString)" }

    func putAside(for server: UUID) {
        store(ServerChoices(lyricsOffsets: lyricsOffsets, playlistOrders: playlistOrders, downloadFavorites: downloadFavorites, lastSync: lastSync,
                            serverConverts: serverConverts, conversionChecked: conversionChecked, dismissedQueue: dismissedQueue,
                            handledRequests: handledRequests), Self.key(for: server))
    }

    /// Brings back what was put aside for this server, or starts from nothing.
    func takeBack(for server: UUID) {
        let choices = Self.load(defaults, Self.key(for: server)) ?? ServerChoices()
        lyricsOffsets = choices.lyricsOffsets
        playlistOrders = choices.playlistOrders
        downloadFavorites = choices.downloadFavorites
        lastSync = choices.lastSync
        serverConverts = choices.serverConverts
        conversionChecked = choices.conversionChecked
        dismissedQueue = choices.dismissedQueue
        handledRequests = choices.handledRequests ?? []
        defaults.removeObject(forKey: Self.key(for: server))
    }

    /// Another server may do what the last one could not.
    func forgetConversion() {
        serverConverts = nil
        conversionChecked = nil
    }

    private func store<Value: Encodable>(_ value: Value, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<Value: Decodable>(_ defaults: UserDefaults, _ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }
}
