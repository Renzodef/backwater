import CryptoKit
import Foundation

public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPTransport {}

public struct SubsonicCredentials: Codable, Hashable, Sendable {
    public var username: String
    public var token: String
    public var salt: String

    public init(username: String, token: String, salt: String) {
        self.username = username
        self.token = token
        self.salt = salt
    }

    public init(username: String, password: String, salt: String = SubsonicCredentials.randomSalt()) {
        self.username = username
        self.salt = salt
        let digest = Insecure.MD5.hash(data: Data((password + salt).utf8))
        self.token = digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func randomSalt() -> String {
        (0..<12).map { _ in String(format: "%x", Int.random(in: 0..<16)) }.joined()
    }
}

public enum StreamQuality: String, Codable, CaseIterable, Sendable {
    case original
    case high
    case medium
    case low

    public var maxBitRate: Int? {
        switch self {
        case .original: nil
        case .high: 320
        case .medium: 192
        case .low: 128
        }
    }
}

/// A place in a song that the server keeps for one account, with a note.
public struct SongBookmark: Equatable, Sendable {
    public var songID: String
    public var comment: String

    public init(songID: String, comment: String) {
        self.songID = songID
        self.comment = comment
    }
}

public struct SubsonicClient: Sendable {
    public static let apiVersion = "1.16.1"
    public static let nativeSuffixes: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "alac", "caf", "mp4"]

    public let baseURL: URL
    public let credentials: SubsonicCredentials
    public let clientName: String
    private let transport: any HTTPTransport

    public init(baseURL: URL, credentials: SubsonicCredentials,
                clientName: String = "Backwater", transport: any HTTPTransport = URLSession.server) {
        self.baseURL = baseURL
        self.credentials = credentials
        self.clientName = clientName
        self.transport = transport
    }

    public static func normalizedBaseURL(from text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") { value = "https://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        for suffix in ["/rest", "/app"] where value.lowercased().hasSuffix(suffix) {
            value.removeLast(suffix.count)
        }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    public func url(_ endpoint: String, _ query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(url: baseURL.appending(path: "rest/\(endpoint)"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "u", value: credentials.username),
            URLQueryItem(name: "t", value: credentials.token),
            URLQueryItem(name: "s", value: credentials.salt),
            URLQueryItem(name: "v", value: Self.apiVersion),
            URLQueryItem(name: "c", value: clientName),
            URLQueryItem(name: "f", value: "json"),
        ] + query
        let encoded = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components.percentEncodedQuery = encoded
        return components.url!
    }

    func send<Body: Decodable>(_ endpoint: String, _ query: [URLQueryItem] = [],
                              as type: Body.Type = EmptyBody.self,
                              timeout: TimeInterval = 30) async throws -> Envelope<Body>.Response {
        var request = ServerGate.request(for: url(endpoint, query))
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError {
            throw SubsonicError.unreachable(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SubsonicError.http(http.statusCode)
        }
        let envelope: Envelope<Body>
        do {
            envelope = try SubsonicDates.decoder().decode(Envelope<Body>.self, from: data)
        } catch {
            if (try? SubsonicDates.decoder().decode(Envelope<EmptyBody>.self, from: data)) == nil {
                throw SubsonicError.notSubsonic
            }
            throw error
        }
        if let failure = envelope.response.error {
            throw SubsonicError(code: failure.code, message: failure.message ?? "")
        }
        return envelope.response
    }

    func body<Body: Decodable>(_ endpoint: String, _ query: [URLQueryItem] = [], as type: Body.Type, timeout: TimeInterval = 30) async throws -> Body {
        guard let body = try await send(endpoint, query, as: type, timeout: timeout).body else { throw SubsonicError.notSubsonic }
        return body
    }

    // MARK: System

    public func ping(timeout: TimeInterval = 15) async throws -> ServerInfo {
        let response = try await send("ping", timeout: timeout)
        return ServerInfo(version: response.version ?? Self.apiVersion, type: response.type,
                          serverVersion: response.serverVersion, openSubsonic: response.openSubsonic ?? false)
    }

    // MARK: Browsing

    public func artists() async throws -> [Artist] {
        try await body("getArtists", as: ArtistsBody.self).artists.index.flatMap(\.artist)
    }

    public func artist(id: String) async throws -> ArtistDetail {
        let payload = try await body("getArtist", [URLQueryItem(name: "id", value: id)], as: ArtistBody.self).artist
        return ArtistDetail(artist: payload.artist, albums: payload.album)
    }

    public func artistInfo(id: String) async throws -> ArtistInfo {
        let info = try await body("getArtistInfo2", [URLQueryItem(name: "id", value: id), URLQueryItem(name: "count", value: "12")],
                                  as: ArtistInfoBody.self).artistInfo2
        return ArtistInfo(biography: info.biography?.strippingHTML, largeImageUrl: info.largeImageUrl,
                          similarArtists: info.similarArtist)
    }

    public func album(id: String) async throws -> AlbumDetail {
        let payload = try await body("getAlbum", [URLQueryItem(name: "id", value: id)], as: AlbumBody.self).album
        return AlbumDetail(album: payload.album, songs: payload.song)
    }

    public func song(id: String) async throws -> Song {
        try await body("getSong", [URLQueryItem(name: "id", value: id)], as: SongBody.self).song
    }

    public func albums(_ kind: AlbumListKind, size: Int = 50, offset: Int = 0) async throws -> [Album] {
        try await body("getAlbumList2", [
            URLQueryItem(name: "type", value: kind.rawValue),
            URLQueryItem(name: "size", value: String(size)),
            URLQueryItem(name: "offset", value: String(offset)),
        ], as: AlbumListBody.self).albumList2.album
    }

    public func allAlbums(pageSize: Int = 500, limit: Int = 50_000) async throws -> [Album] {
        var result: [Album] = []
        var offset = 0
        while result.count < limit {
            let page = try await albums(.alphabeticalByName, size: pageSize, offset: offset)
            result += page
            if page.count < pageSize { break }
            offset += pageSize
        }
        return result
    }

    public func randomSongs(count: Int = 50, genre: String? = nil) async throws -> [Song] {
        let query = [URLQueryItem(name: "size", value: String(count))] + (genre.map { [URLQueryItem(name: "genre", value: $0)] } ?? [])
        return try await body("getRandomSongs", query, as: RandomSongsBody.self).randomSongs.song
    }

    public func search(_ text: String, artistCount: Int = 8, albumCount: Int = 12, songCount: Int = 30) async throws -> SearchResults {
        let result = try await body("search3", [
            URLQueryItem(name: "query", value: text),
            URLQueryItem(name: "artistCount", value: String(artistCount)),
            URLQueryItem(name: "albumCount", value: String(albumCount)),
            URLQueryItem(name: "songCount", value: String(songCount)),
        ], as: SearchBody.self).searchResult3
        return SearchResults(artists: result.artist, albums: result.album, songs: result.song)
    }

    // MARK: Favourites

    public func starred() async throws -> Starred {
        Starred(songs: try await body("getStarred2", as: StarredBody.self).starred2.song)
    }

    public func setStarred(_ starred: Bool, _ target: StarTarget) async throws {
        _ = try await send(starred ? "star" : "unstar", [target.queryItem])
    }

    // MARK: Playlists

    /// An address has a limited length.
    private static let songsPerRequest = 200

    public func playlists() async throws -> [Playlist] {
        try await body("getPlaylists", as: PlaylistsBody.self).playlists.playlist
    }

    public func playlist(id: String) async throws -> PlaylistDetail {
        let payload = try await body("getPlaylist", [URLQueryItem(name: "id", value: id)], as: PlaylistBody.self).playlist
        return PlaylistDetail(playlist: payload.playlist, songs: payload.entry)
    }

    @discardableResult
    public func createPlaylist(name: String, songIDs: [String] = []) async throws -> Playlist? {
        let query = [URLQueryItem(name: "name", value: name)] + songIDs.prefix(Self.songsPerRequest).map { URLQueryItem(name: "songId", value: $0) }
        let playlist = try await send("createPlaylist", query, as: OptionalPlaylistBody.self).body?.playlist?.playlist
        let rest = Array(songIDs.dropFirst(Self.songsPerRequest))
        if let playlist, !rest.isEmpty { try await updatePlaylist(id: playlist.id, adding: rest) }
        return playlist
    }

    public func replacePlaylistSongs(id: String, songIDs: [String]) async throws {
        let query = [URLQueryItem(name: "playlistId", value: id)] + songIDs.map { URLQueryItem(name: "songId", value: $0) }
        _ = try await send("createPlaylist", query)
    }

    public func updatePlaylist(id: String, name: String? = nil, comment: String? = nil,
                               adding songIDs: [String] = [], removingIndexes: [Int] = []) async throws {
        var query = [URLQueryItem(name: "playlistId", value: id)]
        if let name { query.append(URLQueryItem(name: "name", value: name)) }
        if let comment { query.append(URLQueryItem(name: "comment", value: comment)) }
        query += songIDs.prefix(Self.songsPerRequest).map { URLQueryItem(name: "songIdToAdd", value: $0) }
        query += removingIndexes.map { URLQueryItem(name: "songIndexToRemove", value: String($0)) }
        _ = try await send("updatePlaylist", query)
        let rest = Array(songIDs.dropFirst(Self.songsPerRequest))
        if !rest.isEmpty { try await updatePlaylist(id: id, adding: rest) }
    }

    public func deletePlaylist(id: String) async throws {
        _ = try await send("deletePlaylist", [URLQueryItem(name: "id", value: id)])
    }

    // MARK: Lyrics

    public func lyrics(songID: String) async throws -> Lyrics? {
        // Older servers do not know "enhanced" and answer without the times of the words.
        let list = try await send("getLyricsBySongId", [URLQueryItem(name: "id", value: songID), URLQueryItem(name: "enhanced", value: "true")], as: LyricsBody.self)
            .body?.lyricsList?.structuredLyrics.filter { $0.kind == nil || $0.kind == "main" } ?? []
        let chosen = list.first(where: { $0.synced == true && !$0.line.isEmpty }) ?? list.first(where: { !$0.line.isEmpty })
        guard let chosen else { return nil }
        return Lyrics(structured: chosen)
    }

    // MARK: Playback reporting

    public func scrobble(songID: String, submission: Bool, at date: Date = Date()) async throws {
        _ = try await send("scrobble", [
            URLQueryItem(name: "id", value: songID),
            URLQueryItem(name: "submission", value: submission ? "true" : "false"),
            URLQueryItem(name: "time", value: String(Int(date.timeIntervalSince1970 * 1000))),
        ])
    }

    public func songs(ofGenre genre: String, count: Int = 200) async throws -> [Song] {
        try await body("getSongsByGenre", [URLQueryItem(name: "genre", value: genre), URLQueryItem(name: "count", value: String(count))],
                       as: GenreSongsBody.self).songsByGenre.song
    }

    // MARK: Shared queue

    public func savePlayQueue(songIDs: [String], currentID: String, position: TimeInterval) async throws {
        _ = try await send("savePlayQueue", songIDs.map { URLQueryItem(name: "id", value: $0) } + [
            URLQueryItem(name: "current", value: currentID),
            URLQueryItem(name: "position", value: String(Int(max(0, position) * 1000))),
        ])
    }

    /// Leaves nothing to go on with on another device. Servers that do not know OpenSubsonic may refuse it.
    public func clearPlayQueue() async throws {
        _ = try await send("savePlayQueue")
    }

    /// Nil when nothing was saved yet.
    public func playQueue() async throws -> SavedQueue? {
        guard let queue = try await send("getPlayQueue", as: PlayQueueBody.self).body?.playQueue, !queue.entry.isEmpty else { return nil }
        return SavedQueue(songs: queue.entry, currentID: queue.current, position: (queue.position ?? 0) / 1000,
                          changed: queue.changed, changedBy: queue.changedBy)
    }

    // MARK: Bookmarks

    public func bookmarks(timeout: TimeInterval = 30) async throws -> [SongBookmark] {
        try await body("getBookmarks", as: BookmarksBody.self, timeout: timeout).bookmarks.bookmark
            .map { SongBookmark(songID: $0.entry?.id ?? "", comment: $0.comment ?? "") }
    }

    /// A song has only one bookmark, so this replaces the one it had.
    public func saveBookmark(songID: String, comment: String) async throws {
        _ = try await send("createBookmark", [
            URLQueryItem(name: "id", value: songID), URLQueryItem(name: "position", value: "0"), URLQueryItem(name: "comment", value: comment),
        ])
    }

    public func deleteBookmark(songID: String) async throws {
        _ = try await send("deleteBookmark", [URLQueryItem(name: "id", value: songID)])
    }

    // MARK: Media URLs

    public func needsTranscoding(_ song: Song) -> Bool {
        guard let suffix = song.suffix?.lowercased() else { return false }
        return !Self.nativeSuffixes.contains(suffix)
    }

    /// True when the server has to convert the song, which needs ffmpeg there.
    public func converts(_ song: Song, quality: StreamQuality) -> Bool {
        quality.maxBitRate != nil || needsTranscoding(song)
    }

    /// True when the file cannot be sent as it is. An MP3 that is small enough already can.
    public func mustConvert(_ song: Song, quality: StreamQuality) -> Bool {
        guard converts(song, quality: quality) else { return false }
        return song.suffix?.lowercased() != "mp3" || (song.bitRate ?? 0) > (quality.maxBitRate ?? .max)
    }

    /// A guessed length helps a player that needs one, but the connection of a converted song then ends with an error.
    public func streamURL(for song: Song, quality: StreamQuality, guessesLength: Bool = true) -> URL {
        var query = [URLQueryItem(name: "id", value: song.id)]
        if let bitRate = quality.maxBitRate {
            query.append(URLQueryItem(name: "maxBitRate", value: String(bitRate)))
            query.append(URLQueryItem(name: "format", value: "mp3"))
            if guessesLength { query.append(URLQueryItem(name: "estimateContentLength", value: "true")) }
        } else if needsTranscoding(song) {
            query.append(URLQueryItem(name: "maxBitRate", value: "320"))
            query.append(URLQueryItem(name: "format", value: "mp3"))
            if guessesLength { query.append(URLQueryItem(name: "estimateContentLength", value: "true")) }
        } else {
            query.append(URLQueryItem(name: "format", value: "raw"))
        }
        return url("stream", query)
    }

    /// What the song takes on the device. The size of a converted one follows from its length.
    public func storedSize(of song: Song, quality: StreamQuality) -> Int64 {
        guard mustConvert(song, quality: quality), let duration = song.duration else { return song.size ?? Song.usualSize }
        return Int64(duration) * Int64(quality.maxBitRate ?? 320) * 125
    }

    public func storedFileExtension(for song: Song, quality: StreamQuality) -> String {
        if converts(song, quality: quality) { return "mp3" }
        return song.suffix?.lowercased() ?? "mp3"
    }

    public func coverArtURL(id: String, size: Int? = nil) -> URL {
        var query = [URLQueryItem(name: "id", value: id)]
        if let size { query.append(URLQueryItem(name: "size", value: String(size))) }
        return url("getCoverArt", query)
    }
}

private extension String {
    var strippingHTML: String {
        replacingOccurrences(of: #"<a [^>]*>.*?</a>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
