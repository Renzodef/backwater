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
    /// What the server says about albums that are here with some songs only. A song alone does not know whose album it is on.
    private var partialAlbums: [String: Album] = [:]
    /// Songs with a star, by album, where the user wanted only those. A star may move later, but these stay the chosen ones.
    public private(set) var starSongs: [String: Set<String>] = [:]
    /// The songs of albums that are here, as the server gave them when somebody last looked.
    private var contents: [String: Contents] = [:]

    private struct Contents: Codable, Equatable, Sendable {
        var songs: Set<String>
        /// The number that the list of albums gave then. Once it gives another one, the songs may have changed too.
        var listed: Int?
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        songs = try container.decodeIfPresent([String: DownloadedSong].self, forKey: .songs) ?? [:]
        pinnedAlbums = try container.decodeIfPresent([String: Album].self, forKey: .pinnedAlbums) ?? [:]
        pinnedPlaylists = try container.decodeIfPresent([String: Playlist].self, forKey: .pinnedPlaylists) ?? [:]
        playlistSongs = try container.decodeIfPresent([String: [String]].self, forKey: .playlistSongs) ?? [:]
        partialAlbums = try container.decodeIfPresent([String: Album].self, forKey: .partialAlbums) ?? [:]
        starSongs = try container.decodeIfPresent([String: Set<String>].self, forKey: .starSongs) ?? [:]
        contents = try container.decodeIfPresent([String: Contents].self, forKey: .contents) ?? [:]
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

    /// The whole album is wanted.
    public mutating func pin(_ detail: AlbumDetail) {
        pin(detail.album)
        _ = learn(detail)
    }

    public mutating func pin(_ album: Album) {
        pinnedAlbums[album.id] = album
        partialAlbums[album.id] = nil
        starSongs[album.id] = nil
    }

    /// From now on only the songs with a star are wanted. Those that had one before stay with them.
    public mutating func choose(stars: Set<String>, ofAlbum id: String) {
        let before = (starSongs[id] ?? []).intersection(songs.keys)
        unpinAlbum(id)
        starSongs[id] = before.union(stars)
    }

    /// The user no longer wants these songs. Returns whether any had been chosen for its star.
    public mutating func forgetStars(_ songIDs: Set<String>) -> Bool {
        let changed = starSongs.filter { !$0.value.isDisjoint(with: songIDs) }
        for (id, stars) in changed {
            let left = stars.subtracting(songIDs)
            starSongs[id] = left.isEmpty ? nil : left
        }
        return !changed.isEmpty
    }

    /// The server has another file for a song that was chosen for its star.
    public mutating func renewStar(_ old: String, as new: String) {
        for (id, stars) in starSongs where stars.contains(old) { starSongs[id] = stars.subtracting([old]).union([new]) }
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

    /// True when a downloaded album or playlist still needs this song, or when it was chosen for its star.
    public func isKept(songID: String, albumID: String) -> Bool {
        pinnedAlbums[albumID] != nil || starSongs[albumID]?.contains(songID) == true || playlistSongs.values.contains { $0.contains(songID) }
    }

    /// Albums of which every song is here, no matter how they came. The songs themselves decide where they are known:
    /// Navidrome also counts files that were replaced, until a full scan forgets them.
    public var completeAlbums: Set<String> {
        Set(songIDsByAlbum.lazy.filter { id, songs in
            let listed = (pinnedAlbums[id] ?? partialAlbums[id])?.songCount
            if let known = contents[id], known.listed == listed { return known.songs.isSubset(of: songs) }
            guard let listed else { return false }
            return songs.count >= listed
        }.map(\.key))
    }

    /// Albums of which only their songs can tell whether they are complete. One that nobody wanted as a whole is among
    /// them when half of the number is here. That is all of it where every file was replaced once.
    public var unclearAlbums: Set<String> {
        Set(songIDsByAlbum.lazy.filter { id, songs in
            guard let album = pinnedAlbums[id] ?? partialAlbums[id] else { return false }
            if let known = contents[id] { return known.listed != album.songCount }
            guard songs.count != album.songCount else { return false }
            return pinnedAlbums[id] != nil || songs.count * 2 >= album.songCount ?? .max
        }.map(\.key))
    }

    /// Takes over which songs an album has. Returns whether anything changed.
    public mutating func learn(_ detail: AlbumDetail) -> Bool {
        let id = detail.album.id
        let known = pinnedAlbums[id] ?? partialAlbums[id]
        let song = songs.values.first { $0.song.albumId == id }?.song
        guard known != nil || song != nil, isSame(detail.album, as: known, with: song) else { return false }
        let fresh = Contents(songs: Set(detail.songs.map(\.id)), listed: (known ?? detail.album).songCount)
        guard !fresh.songs.isEmpty, fresh != contents[id] else { return false }
        contents[id] = fresh
        return true
    }

    /// Another server may use the same number for something else.
    private func isSame(_ album: Album, as known: Album?, with song: Song?) -> Bool {
        album.name == known?.name || album.name == song?.album
            || album.artistId.map { $0 == known?.artistId || $0 == song?.artistId } == true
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

    /// The album is no longer wanted, neither as a whole nor for its stars. For as long as a song of it stays, it is listed as before.
    public mutating func unpinAlbum(_ id: String) {
        starSongs[id] = nil
        guard var album = pinnedAlbums.removeValue(forKey: id) else { return }
        album.created = songs.values.filter { $0.song.albumId == id }.map(\.addedAt).max()
        partialAlbums[id] = album
    }

    /// Albums of which nothing is known here but their songs.
    public var unknownAlbums: Set<String> {
        Set(songs.values.compactMap(\.song.albumId)).subtracting(pinnedAlbums.keys).subtracting(partialAlbums.keys)
    }

    /// Takes over what the server says about the albums that are here. Returns whether anything changed.
    public mutating func describe(_ albums: [Album]) -> Bool {
        let songs = Dictionary(songs.values.map { ($0.song.albumId ?? "", $0.song) }) { first, _ in first }
        var changed = false
        for var album in albums {
            guard let song = songs[album.id] else { continue }
            let known = pinnedAlbums[album.id] ?? partialAlbums[album.id]
            guard isSame(album, as: known, with: song) else { continue }
            if let pinned = pinnedAlbums[album.id] {
                album.songCount = album.songCount ?? pinned.songCount
                guard album != pinned else { continue }
                pinnedAlbums[album.id] = album
            } else {
                // The date is the one of the download.
                album.created = partialAlbums[album.id]?.created
                guard album != partialAlbums[album.id] else { continue }
                partialAlbums[album.id] = album
            }
            changed = true
        }
        return changed
    }

    /// Forgets the albums that have no song left.
    public mutating func forgetEmptyAlbums() {
        guard !partialAlbums.isEmpty || !contents.isEmpty else { return }
        let ids = Set(songs.values.compactMap(\.song.albumId))
        partialAlbums = partialAlbums.filter { ids.contains($0.key) }
        contents = contents.filter { ids.contains($0.key) || pinnedAlbums[$0.key] != nil }
    }

    public mutating func unpinPlaylist(_ id: String) {
        pinnedPlaylists.removeValue(forKey: id)
        playlistSongs.removeValue(forKey: id)
    }

    public mutating func unpinAll() {
        for id in pinnedAlbums.keys { unpinAlbum(id) }
        starSongs.removeAll()
        pinnedPlaylists.removeAll()
        playlistSongs.removeAll()
    }

    public mutating func removeAll() {
        songs.removeAll()
        pinnedAlbums.removeAll()
        partialAlbums.removeAll()
        contents.removeAll()
        starSongs.removeAll()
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
            let partial = partialAlbums[id]
            var album = pinnedAlbums[id] ?? partial ?? Album(id: id, name: first.album ?? "", artist: first.artist, artistId: first.artistId,
                                                             coverArt: first.coverArt, year: first.year, genre: first.genre)
            album.songCount = entries.count
            album.duration = entries.reduce(0) { $0 + ($1.song.duration ?? 0) }
            album.created = (entries.map(\.addedAt) + [partial?.created].compactMap(\.self)).max()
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
