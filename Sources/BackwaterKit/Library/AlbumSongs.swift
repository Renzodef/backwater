/// Some songs of one album, in the order of the record.
public struct AlbumSongs: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String?
    /// Nil when the songs are by different artists.
    public var artist: String?
    public var coverArt: String?
    public var songs: [Song]
}

extension Sequence<Song> {
    /// Puts the songs of an album together. The album whose song comes first is the first one.
    public func byAlbum() -> [AlbumSongs] {
        var order: [String] = []
        var groups: [String: [Song]] = [:]
        for song in self {
            let key = song.albumId ?? "title:\(song.album ?? "")"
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
