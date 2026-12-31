import Foundation

/// Remembers which favorites were already handled, so a download that was removed by hand does not come back,
/// and which songs are on the device only because of a heart, so they can go when the heart goes.
public struct FavoriteDownloads: Codable, Equatable, Sendable {
    public struct Plan: Equatable, Sendable {
        public var songs: [Song] = []
        public var removedSongs: [String] = []

        public init() {}

        public var isEmpty: Bool { songs.isEmpty && removedSongs.isEmpty }
    }

    private enum CodingKeys: String, CodingKey {
        case songs
        case owned
    }

    private enum FormerKeys: String, CodingKey {
        case albums
    }

    private var songs: Set<String> = []
    /// Songs downloaded because of a heart, with their album.
    private var owned: [String: String] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        songs = try container.decode(Set<String>.self, forKey: .songs)
        owned = try container.decode([String: String].self, forKey: .owned)
        // Version 1.0 had hearts for albums too. What they brought stays, as if the user had downloaded it.
        let albums = try? decoder.container(keyedBy: FormerKeys.self).decodeIfPresent([String: Bool].self, forKey: .albums)
        if let albums { owned = owned.filter { songs.contains($0.key) || albums[$0.value] == nil } }
    }

    /// Records the changes and returns what to do. Pass `removing` only with a list that came from the server.
    /// An album that is complete on the device stays complete, also when a heart on it goes.
    public mutating func plan(for starred: Starred, index: DownloadIndex, removing: Bool) -> Plan {
        var plan = Plan()
        if removing {
            let ids = Set(starred.songs.map(\.id))
            songs.formIntersection(ids)
            let gone = owned.filter { !ids.contains($0.key) }
            let complete = gone.isEmpty ? [] : index.completeAlbums
            for (id, albumID) in gone {
                owned[id] = nil
                if !complete.contains(albumID), !index.isKept(songID: id, albumID: albumID) { plan.removedSongs.append(id) }
            }
            plan.removedSongs.sort()
        }
        for song in starred.songs where songs.insert(song.id).inserted && !index.contains(song.id) {
            plan.songs.append(song)
        }
        return plan
    }

    /// The user wants none of what the hearts brought. Returns the songs that go, also from albums that are complete.
    public mutating func withdraw(from index: DownloadIndex) -> [String] {
        let removed = owned.filter { !index.isKept(songID: $0.key, albumID: $0.value) }.keys.sorted()
        songs.removeAll()
        owned.removeAll()
        return removed
    }

    /// For songs that nobody had asked for before the heart.
    public mutating func own(_ songs: [Song]) {
        for song in songs { owned[song.id] = song.albumId ?? "" }
    }

    /// The user asked for these downloads, so taking a heart away no longer removes them.
    public mutating func release(songs: [Song]) {
        for song in songs { owned[song.id] = nil }
    }

    /// For an address that may belong to another library: nothing on the device depends on a heart any more.
    public mutating func releaseAll() {
        owned.removeAll()
    }

    /// After every download was removed by hand: the current favorites must not come back on their own.
    public mutating func removedAll(_ starred: Starred) {
        owned.removeAll()
        songs.formUnion(starred.songs.map(\.id))
    }

    /// Turning the setting on again brings back favorites that are not on the device.
    public mutating func forgetMissing(from index: DownloadIndex) {
        songs = songs.filter { index.contains($0) }
    }
}
