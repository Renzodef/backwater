import Foundation

/// Remembers which favorites were already handled, so a download that was removed by hand does not come back,
/// and which songs are on the device only because of a heart, so they can go when the heart goes.
public struct FavoriteDownloads: Codable, Equatable, Sendable {
    public struct Plan: Equatable, Sendable {
        public var songs: [Song] = []
        /// Albums whose songs must be listed first. `handle(albumID:isOwned:)` records them once that is done.
        public var albums: [Album] = []
        public var removedSongs: [String] = []

        public init() {}

        public var isEmpty: Bool { songs.isEmpty && albums.isEmpty && removedSongs.isEmpty }
    }

    private var songs: Set<String> = []
    /// True when the album was downloaded because of the heart.
    private var albums: [String: Bool] = [:]
    /// Songs downloaded because of a heart, with their album.
    private var owned: [String: String] = [:]

    public init() {}

    /// Records the changes and returns what to do. `index` loses the albums that are no longer favorites.
    /// Pass `removing` only with a list that came from the server.
    public mutating func plan(for starred: Starred, index: inout DownloadIndex, removing: Bool) -> Plan {
        var plan = Plan()
        if removing {
            let starredSongs = Set(starred.songs.map(\.id))
            let starredAlbums = Set(starred.albums.map(\.id))
            songs.formIntersection(starredSongs)
            for (id, isOwned) in albums where !starredAlbums.contains(id) {
                albums[id] = nil
                if isOwned { index.unpinAlbum(id) }
            }
            for (id, albumID) in owned where !starredSongs.contains(id) && !starredAlbums.contains(albumID) {
                owned[id] = nil
                if !index.isKept(songID: id, albumID: albumID) { plan.removedSongs.append(id) }
            }
            plan.removedSongs.sort()
        }
        for album in starred.albums where albums[album.id] == nil {
            if index.pinnedAlbums[album.id] == nil {
                plan.albums.append(album)
            } else {
                albums[album.id] = false
            }
        }
        for song in starred.songs where songs.insert(song.id).inserted && !index.contains(song.id) {
            plan.songs.append(song)
        }
        return plan
    }

    public func needs(albumID: String) -> Bool { albums[albumID] == nil }

    public mutating func handle(albumID: String, isOwned: Bool) {
        albums[albumID] = isOwned
    }

    /// For songs that nobody had asked for before the heart.
    public mutating func own(_ songs: [Song]) {
        for song in songs { owned[song.id] = song.albumId ?? "" }
    }

    /// The user asked for these downloads, so taking a heart away no longer removes them.
    public mutating func release(songs: [Song], albumID: String? = nil) {
        for song in songs { owned[song.id] = nil }
        if let albumID, albums[albumID] != nil { albums[albumID] = false }
    }

    /// For an address that may belong to another library: nothing on the device depends on a heart any more.
    public mutating func releaseAll() {
        owned.removeAll()
        albums = albums.mapValues { _ in false }
    }

    /// After every download was removed by hand: the current favorites must not come back on their own.
    public mutating func removedAll(_ starred: Starred) {
        owned.removeAll()
        songs.formUnion(starred.songs.map(\.id))
        for album in starred.albums { albums[album.id] = false }
    }

    /// Turning the setting on again brings back favorites that are not on the device.
    public mutating func forgetMissing(from index: DownloadIndex) {
        songs = songs.filter { index.contains($0) }
        albums = albums.filter { index.pinnedAlbums[$0.key] != nil }
    }
}
