/// Some songs of one album, in the order of the record.
public struct AlbumSongs: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String?
    /// Nil when the songs are by different artists.
    public var artist: String?
    public var coverArt: String?
    public var songs: [Song]
}

extension Song {
    fileprivate var albumKey: String { albumId ?? "title:\(album ?? "")" }
}

extension [Song] {
    /// The list of downloads after something changed. What has arrived stays in its place as long as its album is
    /// not complete, so that few rows move. Then it makes room, and what is loading stays at the top.
    public func listed(arriving: [Song], isStored: (String) -> Bool) -> [Song] {
        guard !arriving.isEmpty else { return filter { isStored($0.id) } }
        let ids = Set(arriving.map(\.id)), known = Set(map(\.id)), albums = Set(arriving.map(\.albumKey))
        return filter { ids.contains($0.id) || albums.contains($0.albumKey) && isStored($0.id) } + arriving.filter { !known.contains($0.id) }
    }
}

extension Sequence<Song> {
    /// Puts the songs of an album together. The album whose song comes first is the first one.
    public func byAlbum() -> [AlbumSongs] {
        var order: [String] = []
        var groups: [String: [Song]] = [:]
        for song in self {
            let key = song.albumKey
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(song)
        }
        return order.map { key in
            let songs = (groups[key] ?? []).enumerated().sorted {
                ($0.element.discNumber ?? 1, $0.element.track ?? .max, $0.offset) < ($1.element.discNumber ?? 1, $1.element.track ?? .max, $1.offset)
            }.map(\.element)
            let artists = Set(songs.map { $0.artist ?? "" })
            return AlbumSongs(id: key, title: songs.first?.album, artist: artists.count == 1 ? songs.first?.artist : nil,
                              coverArt: songs.first { $0.coverArt != nil }?.coverArt, songs: songs)
        }
    }
}
