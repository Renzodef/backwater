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

public struct SubsonicClient: Sendable {
    public static let apiVersion = "1.16.1"
    public static let nativeSuffixes: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "alac", "caf", "mp4"]

    public let baseURL: URL
    public let credentials: SubsonicCredentials
    public let clientName: String
    private let transport: any HTTPTransport

    public init(baseURL: URL, credentials: SubsonicCredentials,
                clientName: String = "Backwater", transport: any HTTPTransport = URLSession.shared) {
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
        var request = URLRequest(url: url(endpoint, query))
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

    private func body<Body: Decodable>(_ endpoint: String, _ query: [URLQueryItem] = [], as type: Body.Type) async throws -> Body {
        guard let body = try await send(endpoint, query, as: type).body else { throw SubsonicError.notSubsonic }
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

    public func topSongs(artistName: String, count: Int = 10) async throws -> [Song] {
        try await body("getTopSongs", [URLQueryItem(name: "artist", value: artistName), URLQueryItem(name: "count", value: String(count))],
                       as: TopSongsBody.self).topSongs.song
    }

    public func album(id: String) async throws -> AlbumDetail {
        let payload = try await body("getAlbum", [URLQueryItem(name: "id", value: id)], as: AlbumBody.self).album
        return AlbumDetail(album: payload.album, songs: payload.song)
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

    public func randomSongs(count: Int = 50) async throws -> [Song] {
        try await body("getRandomSongs", [URLQueryItem(name: "size", value: String(count))], as: RandomSongsBody.self).randomSongs.song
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

    /// Every song of the library, a few pages at a time. An empty search lists everything.
    public func allSongs(pageSize: Int = 500, limit: Int = 200_000, progress: @Sendable (Int) async -> Void = { _ in }) async throws -> [Song] {
        var result: [Song] = []
        for offset in stride(from: 0, to: limit, by: pageSize * 3) {
            async let first = songPage(offset: offset, size: pageSize)
            async let second = songPage(offset: offset + pageSize, size: pageSize)
            async let third = songPage(offset: offset + pageSize * 2, size: pageSize)
            let pages = try await [first, second, third]
            result += pages.joined()
            await progress(result.count)
            // A page can be short because an entry could not be read, so only an empty one is the end.
            if pages.contains(where: \.isEmpty) { break }
        }
        var seen = Set<String>()
        return result.filter { seen.insert($0.id).inserted }
    }

    private func songPage(offset: Int, size: Int) async throws -> [Song] {
        try await body("search3", [
            URLQueryItem(name: "query", value: ""),
            URLQueryItem(name: "artistCount", value: "0"),
            URLQueryItem(name: "albumCount", value: "0"),
            URLQueryItem(name: "songCount", value: String(size)),
            URLQueryItem(name: "songOffset", value: String(offset)),
        ], as: SearchBody.self).searchResult3.song
    }

    // MARK: Favourites

    public func starred() async throws -> Starred {
        let result = try await body("getStarred2", as: StarredBody.self).starred2
        return Starred(artists: result.artist, albums: result.album, songs: result.song)
    }

    public func setStarred(_ starred: Bool, _ target: StarTarget) async throws {
        _ = try await send(starred ? "star" : "unstar", [target.queryItem])
    }

    // MARK: Playlists

    public func playlists() async throws -> [Playlist] {
        try await body("getPlaylists", as: PlaylistsBody.self).playlists.playlist
    }

    public func playlist(id: String) async throws -> PlaylistDetail {
        let payload = try await body("getPlaylist", [URLQueryItem(name: "id", value: id)], as: PlaylistBody.self).playlist
        return PlaylistDetail(playlist: payload.playlist, songs: payload.entry)
    }

    @discardableResult
    public func createPlaylist(name: String, songIDs: [String] = []) async throws -> Playlist? {
        let query = [URLQueryItem(name: "name", value: name)] + songIDs.map { URLQueryItem(name: "songId", value: $0) }
        return try await send("createPlaylist", query, as: OptionalPlaylistBody.self).body?.playlist?.playlist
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
        query += songIDs.map { URLQueryItem(name: "songIdToAdd", value: $0) }
        query += removingIndexes.map { URLQueryItem(name: "songIndexToRemove", value: String($0)) }
        _ = try await send("updatePlaylist", query)
    }

    public func deletePlaylist(id: String) async throws {
        _ = try await send("deletePlaylist", [URLQueryItem(name: "id", value: id)])
    }

    // MARK: Lyrics

    public func lyrics(songID: String) async throws -> Lyrics? {
        let list = try await send("getLyricsBySongId", [URLQueryItem(name: "id", value: songID)], as: LyricsBody.self)
            .body?.lyricsList?.structuredLyrics ?? []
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

    // MARK: Media URLs

    public func needsTranscoding(_ song: Song) -> Bool {
        guard let suffix = song.suffix?.lowercased() else { return false }
        return !Self.nativeSuffixes.contains(suffix)
    }

    /// True when the server has to convert the song, which needs ffmpeg there.
    public func converts(_ song: Song, quality: StreamQuality) -> Bool {
        quality.maxBitRate != nil || needsTranscoding(song)
    }

    public func streamURL(for song: Song, quality: StreamQuality) -> URL {
        var query = [URLQueryItem(name: "id", value: song.id)]
        if let bitRate = quality.maxBitRate {
            query.append(URLQueryItem(name: "maxBitRate", value: String(bitRate)))
            query.append(URLQueryItem(name: "format", value: "mp3"))
            query.append(URLQueryItem(name: "estimateContentLength", value: "true"))
        } else if needsTranscoding(song) {
            query.append(URLQueryItem(name: "maxBitRate", value: "320"))
            query.append(URLQueryItem(name: "format", value: "mp3"))
            query.append(URLQueryItem(name: "estimateContentLength", value: "true"))
        } else {
            query.append(URLQueryItem(name: "format", value: "raw"))
        }
        return url("stream", query)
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
