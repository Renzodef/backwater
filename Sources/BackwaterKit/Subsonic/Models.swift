import Foundation

public struct Artist: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var sortName: String?
    public var albumCount: Int?
    public var coverArt: String?
    public var artistImageUrl: String?
    public var starred: Date?
    /// From the tags of the files. Navidrome sends an empty text when there is none.
    public var musicBrainzId: String?

    public init(id: String, name: String, sortName: String? = nil, albumCount: Int? = nil,
                coverArt: String? = nil, artistImageUrl: String? = nil, starred: Date? = nil, musicBrainzId: String? = nil) {
        self.id = id
        self.name = name
        self.sortName = sortName
        self.albumCount = albumCount
        self.coverArt = coverArt
        self.artistImageUrl = artistImageUrl
        self.starred = starred
        self.musicBrainzId = musicBrainzId
    }
}

public struct Album: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var artist: String?
    public var artistId: String?
    public var coverArt: String?
    public var songCount: Int?
    public var duration: Int?
    public var playCount: Int?
    public var created: Date?
    public var played: Date?
    public var starred: Date?
    public var year: Int?
    public var genre: String?
    public var sortName: String?
    /// Everyone the album is credited to. A split has more artists than `artistId` can tell.
    public var artists: [ArtistReference]?
    /// The edition from the tags of the files.
    public var musicBrainzId: String?

    public func isBy(_ artist: Artist) -> Bool {
        artistId == artist.id || artists?.contains { $0.id == artist.id } == true
    }

    public struct ArtistReference: Codable, Hashable, Sendable {
        public var id: String

        public init(id: String) {
            self.id = id
        }
    }

    public init(id: String, name: String, artist: String? = nil, artistId: String? = nil,
                coverArt: String? = nil, songCount: Int? = nil, duration: Int? = nil,
                playCount: Int? = nil, created: Date? = nil, played: Date? = nil,
                starred: Date? = nil, year: Int? = nil, genre: String? = nil, sortName: String? = nil, musicBrainzId: String? = nil) {
        self.id = id
        self.name = name
        self.musicBrainzId = musicBrainzId
        self.artist = artist
        self.artistId = artistId
        self.coverArt = coverArt
        self.songCount = songCount
        self.duration = duration
        self.playCount = playCount
        self.created = created
        self.played = played
        self.starred = starred
        self.year = year
        self.genre = genre
        self.sortName = sortName
    }

    enum CodingKeys: String, CodingKey {
        case id, name, title, album, artist, artistId, coverArt, songCount, duration, playCount
        case created, played, starred, year, genre, sortName, artists, musicBrainzId
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name)
            ?? values.decodeIfPresent(String.self, forKey: .title)
            ?? values.decodeIfPresent(String.self, forKey: .album)
            ?? ""
        artist = try values.decodeIfPresent(String.self, forKey: .artist)
        artistId = try values.decodeIfPresent(String.self, forKey: .artistId)
        coverArt = try values.decodeIfPresent(String.self, forKey: .coverArt)
        songCount = try values.decodeIfPresent(Int.self, forKey: .songCount)
        duration = try values.decodeIfPresent(Int.self, forKey: .duration)
        playCount = try values.decodeIfPresent(Int.self, forKey: .playCount)
        created = try values.decodeIfPresent(Date.self, forKey: .created)
        played = try values.decodeIfPresent(Date.self, forKey: .played)
        starred = try values.decodeIfPresent(Date.self, forKey: .starred)
        year = try values.decodeIfPresent(Int.self, forKey: .year)
        genre = try values.decodeIfPresent(String.self, forKey: .genre)
        sortName = try values.decodeIfPresent(String.self, forKey: .sortName)
        artists = try? values.decodeIfPresent([ArtistReference].self, forKey: .artists)
        musicBrainzId = try values.decodeIfPresent(String.self, forKey: .musicBrainzId)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encodeIfPresent(artist, forKey: .artist)
        try values.encodeIfPresent(artistId, forKey: .artistId)
        try values.encodeIfPresent(coverArt, forKey: .coverArt)
        try values.encodeIfPresent(songCount, forKey: .songCount)
        try values.encodeIfPresent(duration, forKey: .duration)
        try values.encodeIfPresent(playCount, forKey: .playCount)
        try values.encodeIfPresent(created, forKey: .created)
        try values.encodeIfPresent(played, forKey: .played)
        try values.encodeIfPresent(starred, forKey: .starred)
        try values.encodeIfPresent(year, forKey: .year)
        try values.encodeIfPresent(genre, forKey: .genre)
        try values.encodeIfPresent(sortName, forKey: .sortName)
        try values.encodeIfPresent(artists, forKey: .artists)
        try values.encodeIfPresent(musicBrainzId, forKey: .musicBrainzId)
    }
}

public struct Song: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var album: String?
    public var albumId: String?
    public var artist: String?
    public var artistId: String?
    public var track: Int?
    public var discNumber: Int?
    public var year: Int?
    public var genre: String?
    public var coverArt: String?
    public var duration: Int?
    public var bitRate: Int?
    public var suffix: String?
    public var contentType: String?
    public var size: Int64?
    public var playCount: Int?
    public var starred: Date?
    public var created: Date?
    public var played: Date?
    public var replayGain: ReplayGain?
    /// The MusicBrainz recording from the tags of the file. Navidrome sends an empty text when there is none.
    public var musicBrainzId: String?

    public init(id: String, title: String, album: String? = nil, albumId: String? = nil,
                artist: String? = nil, artistId: String? = nil, track: Int? = nil,
                discNumber: Int? = nil, year: Int? = nil, genre: String? = nil,
                coverArt: String? = nil, duration: Int? = nil, bitRate: Int? = nil,
                suffix: String? = nil, contentType: String? = nil, size: Int64? = nil,
                playCount: Int? = nil, starred: Date? = nil, created: Date? = nil,
                played: Date? = nil, replayGain: ReplayGain? = nil, musicBrainzId: String? = nil) {
        self.id = id
        self.title = title
        self.album = album
        self.albumId = albumId
        self.artist = artist
        self.artistId = artistId
        self.track = track
        self.discNumber = discNumber
        self.year = year
        self.genre = genre
        self.coverArt = coverArt
        self.duration = duration
        self.bitRate = bitRate
        self.suffix = suffix
        self.contentType = contentType
        self.size = size
        self.playCount = playCount
        self.starred = starred
        self.created = created
        self.played = played
        self.replayGain = replayGain
        self.musicBrainzId = musicBrainzId
    }
}

public struct AlbumDetail: Codable, Hashable, Sendable {
    public var album: Album
    public var songs: [Song]

    public init(album: Album, songs: [Song]) {
        self.album = album
        self.songs = songs
    }

    public var discs: [[Song]] {
        let grouped = Dictionary(grouping: songs) { $0.discNumber ?? 1 }
        return grouped.keys.sorted().map { grouped[$0] ?? [] }
    }
}

public struct ArtistDetail: Codable, Hashable, Sendable {
    public var artist: Artist
    public var albums: [Album]

    public init(artist: Artist, albums: [Album]) {
        self.artist = artist
        self.albums = albums
    }
}

public struct ArtistInfo: Codable, Hashable, Sendable {
    public var biography: String?
    public var largeImageUrl: String?
    public var similarArtists: [Artist]

    public init(biography: String? = nil, largeImageUrl: String? = nil, similarArtists: [Artist] = []) {
        self.biography = biography
        self.largeImageUrl = largeImageUrl
        self.similarArtists = similarArtists
    }
}

public struct Playlist: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var comment: String?
    public var owner: String?
    public var isPublic: Bool?
    public var songCount: Int?
    public var duration: Int?
    public var coverArt: String?
    public var changed: Date?

    public init(id: String, name: String, comment: String? = nil, owner: String? = nil,
                isPublic: Bool? = nil, songCount: Int? = nil, duration: Int? = nil,
                coverArt: String? = nil, changed: Date? = nil) {
        self.id = id
        self.name = name
        self.comment = comment
        self.owner = owner
        self.isPublic = isPublic
        self.songCount = songCount
        self.duration = duration
        self.coverArt = coverArt
        self.changed = changed
    }

    enum CodingKeys: String, CodingKey {
        case id, name, comment, owner, songCount, duration, coverArt, changed
        case isPublic = "public"
    }
}

public struct PlaylistDetail: Codable, Hashable, Sendable {
    public var playlist: Playlist
    public var songs: [Song]

    public init(playlist: Playlist, songs: [Song]) {
        self.playlist = playlist
        self.songs = songs
    }
}

public struct SearchResults: Codable, Hashable, Sendable {
    public var artists: [Artist]
    public var albums: [Album]
    public var songs: [Song]

    public init(artists: [Artist] = [], albums: [Album] = [], songs: [Song] = []) {
        self.artists = artists
        self.albums = albums
        self.songs = songs
    }

    public var isEmpty: Bool { artists.isEmpty && albums.isEmpty && songs.isEmpty }
}

/// The songs with a heart. Navidrome also keeps hearts for albums and artists, which mean nothing here.
public struct Starred: Codable, Hashable, Sendable {
    public var songs: [Song]

    public init(songs: [Song] = []) {
        self.songs = songs
    }
}

public struct ServerInfo: Codable, Hashable, Sendable {
    public var version: String
    public var type: String?
    public var serverVersion: String?
    public var openSubsonic: Bool

    public init(version: String, type: String? = nil, serverVersion: String? = nil, openSubsonic: Bool = false) {
        self.version = version
        self.type = type
        self.serverVersion = serverVersion
        self.openSubsonic = openSubsonic
    }
}

public enum AlbumListKind: String, Sendable, CaseIterable {
    case newest
    case recent
    case frequent
    case random
    case starred
    case alphabeticalByName
    case alphabeticalByArtist
}

public enum StarTarget: Hashable, Sendable, Codable {
    case song(String)
    case album(String)
    case artist(String)

    var queryItem: URLQueryItem {
        switch self {
        case .song(let id): URLQueryItem(name: "id", value: id)
        case .album(let id): URLQueryItem(name: "albumId", value: id)
        case .artist(let id): URLQueryItem(name: "artistId", value: id)
        }
    }
}
