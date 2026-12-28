import Foundation

struct Envelope<Body: Decodable>: Decodable {
    struct Failure: Decodable {
        var code: Int
        var message: String?
    }

    struct Response: Decodable {
        var status: String
        var version: String?
        var type: String?
        var serverVersion: String?
        var openSubsonic: Bool?
        var error: Failure?
        var body: Body?

        enum CodingKeys: String, CodingKey {
            case status, version, type, serverVersion, openSubsonic, error
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            status = try values.decode(String.self, forKey: .status)
            version = try values.decodeIfPresent(String.self, forKey: .version)
            type = try values.decodeIfPresent(String.self, forKey: .type)
            serverVersion = try values.decodeIfPresent(String.self, forKey: .serverVersion)
            openSubsonic = try values.decodeIfPresent(Bool.self, forKey: .openSubsonic)
            error = try values.decodeIfPresent(Failure.self, forKey: .error)
            body = error == nil ? try Body(from: decoder) : nil
        }
    }

    var response: Response

    enum CodingKeys: String, CodingKey {
        case response = "subsonic-response"
    }
}

struct EmptyBody: Decodable {}

@propertyWrapper
struct Lenient<Element: Decodable & Sendable>: Decodable, Sendable {
    var wrappedValue: [Element]

    init(wrappedValue: [Element] = []) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode([Element].self)
    }
}

extension KeyedDecodingContainer {
    func decode<Element>(_ type: Lenient<Element>.Type, forKey key: Key) throws -> Lenient<Element> {
        try decodeIfPresent(type, forKey: key) ?? Lenient()
    }
}

struct ArtistsBody: Decodable {
    struct Index: Decodable {
        @Lenient var artist: [Artist]
    }
    struct Artists: Decodable {
        @Lenient var index: [Index]
    }
    var artists: Artists
}

struct ArtistBody: Decodable {
    struct Payload: Decodable {
        var artist: Artist
        @Lenient var album: [Album]

        enum CodingKeys: String, CodingKey { case album }

        init(from decoder: Decoder) throws {
            artist = try Artist(from: decoder)
            _album = try decoder.container(keyedBy: CodingKeys.self).decode(Lenient<Album>.self, forKey: .album)
        }
    }
    var artist: Payload
}

struct ArtistInfoBody: Decodable {
    struct Info: Decodable {
        var biography: String?
        var largeImageUrl: String?
        @Lenient var similarArtist: [Artist]
    }
    var artistInfo2: Info
}

struct AlbumBody: Decodable {
    struct Payload: Decodable {
        var album: Album
        @Lenient var song: [Song]

        enum CodingKeys: String, CodingKey { case song }

        init(from decoder: Decoder) throws {
            album = try Album(from: decoder)
            _song = try decoder.container(keyedBy: CodingKeys.self).decode(Lenient<Song>.self, forKey: .song)
        }
    }
    var album: Payload
}

struct AlbumListBody: Decodable {
    struct List: Decodable {
        @Lenient var album: [Album]
    }
    var albumList2: List
}

struct SongBody: Decodable {
    var song: Song
}

struct RandomSongsBody: Decodable {
    struct Songs: Decodable {
        @Lenient var song: [Song]
    }
    var randomSongs: Songs
}

struct SimilarSongsBody: Decodable {
    var similarSongs: RandomSongsBody.Songs?
}

struct GenreSongsBody: Decodable {
    var songsByGenre: RandomSongsBody.Songs
}

struct SearchBody: Decodable {
    struct Result: Decodable {
        @Lenient var artist: [Artist]
        @Lenient var album: [Album]
        @Lenient var song: [Song]
    }
    var searchResult3: Result
}

struct StarredBody: Decodable {
    struct Result: Decodable {
        @Lenient var song: [Song]
    }
    var starred2: Result
}

struct PlaylistsBody: Decodable {
    struct List: Decodable {
        @Lenient var playlist: [Playlist]
    }
    var playlists: List
}

struct PlaylistBody: Decodable {
    struct Payload: Decodable {
        var playlist: Playlist
        @Lenient var entry: [Song]

        enum CodingKeys: String, CodingKey { case entry }

        init(from decoder: Decoder) throws {
            playlist = try Playlist(from: decoder)
            _entry = try decoder.container(keyedBy: CodingKeys.self).decode(Lenient<Song>.self, forKey: .entry)
        }
    }
    var playlist: Payload
}

struct BookmarksBody: Decodable {
    struct Bookmark: Decodable {
        struct Entry: Decodable { var id: String }
        var entry: Entry?
        var comment: String?
    }
    struct List: Decodable {
        @Lenient var bookmark: [Bookmark]
    }
    var bookmarks: List
}

struct PlayQueueBody: Decodable {
    struct Queue: Decodable {
        @Lenient var entry: [Song]
        var current: String?
        var position: Double?
        var changed: Date?
        var changedBy: String?
    }
    var playQueue: Queue?
}

struct OptionalPlaylistBody: Decodable {
    var playlist: PlaylistBody.Payload?
}

struct LyricsBody: Decodable {
    struct Line: Decodable {
        var start: Double?
        var value: String
    }
    /// A word or a part of one.
    struct Cue: Decodable, Equatable {
        var start: Double
        var end: Double?
        var value: String?
    }
    /// The words of a line, or of one of the voices in it.
    struct CueLine: Decodable {
        var index: Int
        var end: Double?
        @Lenient var cue: [Cue]
    }
    struct Structured: Decodable {
        var lang: String?
        var offset: Double?
        var synced: Bool?
        /// "translation" and "pronunciation" are not what is sung.
        var kind: String?
        @Lenient var line: [Line]
        @Lenient var cueLine: [CueLine]
    }
    struct List: Decodable {
        @Lenient var structuredLyrics: [Structured]
    }
    var lyricsList: List?
}
