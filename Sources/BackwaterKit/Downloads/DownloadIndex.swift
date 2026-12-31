import Foundation

public struct DownloadedSong: Codable, Identifiable, Hashable, Sendable {
    public var song: Song
    public var fileName: String
    public var bytes: Int64
    public var addedAt: Date

    public var id: String { song.id }

    public init(song: Song, fileName: String, bytes: Int64, addedAt: Date = Date()) {
        self.song = song
        self.fileName = fileName
        self.bytes = bytes
        self.addedAt = addedAt
    }
}

public struct DownloadIndex: Codable, Equatable, Sendable {
    public private(set) var songs: [String: DownloadedSong] = [:]
    public private(set) var pinnedAlbums: [String: Album] = [:]
    public private(set) var pinnedPlaylists: [String: Playlist] = [:]
    public private(set) var playlistSongs: [String: [String]] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        songs = try container.decodeIfPresent([String: DownloadedSong].self, forKey: .songs) ?? [:]
        pinnedAlbums = try container.decodeIfPresent([String: Album].self, forKey: .pinnedAlbums) ?? [:]
        pinnedPlaylists = try container.decodeIfPresent([String: Playlist].self, forKey: .pinnedPlaylists) ?? [:]
        playlistSongs = try container.decodeIfPresent([String: [String]].self, forKey: .playlistSongs) ?? [:]
    }

    public var totalBytes: Int64 { songs.values.reduce(0) { $0 + $1.bytes } }

    public var count: Int { songs.count }

    public func contains(_ songID: String) -> Bool { songs[songID] != nil }

    public func fileName(for songID: String) -> String? { songs[songID]?.fileName }

    public mutating func add(_ entry: DownloadedSong) {
        songs[entry.id] = entry
    }

    @discardableResult
    public mutating func remove(songID: String) -> DownloadedSong? {
        songs.removeValue(forKey: songID)
    }

    public mutating func pin(_ album: Album) {
        pinnedAlbums[album.id] = album
    }

    public mutating func pin(_ playlist: Playlist, songIDs: [String]) {
        pinnedPlaylists[playlist.id] = playlist
        playlistSongs[playlist.id] = songIDs
    }

    public func playlistDetail(id: String) -> PlaylistDetail? {
        guard let playlist = pinnedPlaylists[id], let ids = playlistSongs[id] else { return nil }
        return PlaylistDetail(playlist: playlist, songs: ids.compactMap { songs[$0]?.song })
    }

    public func isComplete(playlistID: String) -> Bool {
        guard let ids = playlistSongs[playlistID] else { return false }
        return ids.allSatisfy { songs[$0] != nil }
    }

    /// True when a downloaded album or playlist still needs this song.
    public func isKept(songID: String, albumID: String) -> Bool {
        pinnedAlbums[albumID] != nil || playlistSongs.values.contains { $0.contains(songID) }
    }

    /// Fills in the loudness and the MusicBrainz recording of songs downloaded before they were stored. Returns whether anything changed.
    public mutating func adoptTags(from fresh: [Song]) -> Bool {
        var changed = false
        for song in fresh {
            guard let stored = songs[song.id]?.song else { continue }
            if let gain = song.replayGain, stored.replayGain != gain {
                songs[song.id]?.song.replayGain = gain
                changed = true
            }
            if let recording = song.musicBrainzId, stored.musicBrainzId != recording {
                songs[song.id]?.song.musicBrainzId = recording
                changed = true
            }
        }
        return changed
    }

    public var coverIDs: Set<String> {
        Set(songs.values.compactMap(\.song.coverArt)).union(pinnedAlbums.values.compactMap(\.coverArt))
    }

    public mutating func unpinAlbum(_ id: String) {
        pinnedAlbums.removeValue(forKey: id)
    }

    public mutating func unpinPlaylist(_ id: String) {
        pinnedPlaylists.removeValue(forKey: id)
        playlistSongs.removeValue(forKey: id)
    }

    public mutating func unpinAll() {
        pinnedAlbums.removeAll()
        pinnedPlaylists.removeAll()
        playlistSongs.removeAll()
    }

    public mutating func removeAll() {
        songs.removeAll()
        pinnedAlbums.removeAll()
        pinnedPlaylists.removeAll()
        playlistSongs.removeAll()
    }

    public var allSongs: [Song] {
        songs.values.sorted { $0.addedAt > $1.addedAt }.map(\.song)
    }

    public func songs(inAlbum albumID: String) -> [Song] {
        songs.values.map(\.song).filter { $0.albumId == albumID }.sorted {
            (($0.discNumber ?? 1), ($0.track ?? 0), $0.title) < (($1.discNumber ?? 1), ($1.track ?? 0), $1.title)
        }
    }

    public var songIDsByAlbum: [String: [String]] {
        songs.values.reduce(into: [:]) { result, entry in
            if let album = entry.song.albumId { result[album, default: []].append(entry.id) }
        }
    }

    public var albums: [Album] {
        let grouped = Dictionary(grouping: songs.values.filter { $0.song.albumId != nil }) { $0.song.albumId! }
        return grouped.map { id, entries in
            let first = entries[0].song
            var album = pinnedAlbums[id] ?? Album(id: id, name: first.album ?? "", artist: first.artist, artistId: first.artistId,
                                                  coverArt: first.coverArt, year: first.year, genre: first.genre)
            album.songCount = entries.count
            album.duration = entries.reduce(0) { $0 + ($1.song.duration ?? 0) }
            album.created = entries.map(\.addedAt).max()
            return album
        }.sorted(by: SortChoice(key: .dateAdded, ascending: false))
    }

    public var artists: [Artist] {
        let grouped = Dictionary(grouping: albums.filter { $0.artistId != nil }) { $0.artistId! }
        return grouped.map { id, albums in
            Artist(id: id, name: albums[0].artist ?? "", albumCount: albums.count, coverArt: albums[0].coverArt)
        }.sorted(by: SortChoice(key: .name, ascending: true))
    }
}

public actor JSONFileStore<Value: Codable & Sendable> {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? BackwaterCoding.decoder().decode(Value.self, from: data)
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try BackwaterCoding.encoder().encode(value).write(to: url, options: .atomic)
    }

    public func delete() {
        try? FileManager.default.removeItem(at: url)
    }
}
