import Foundation
import Testing
@testable import BackwaterKit

final class StubTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: (Int, String)] = [:]
    private(set) var requests: [URL] = []

    func stub(_ endpoint: String, status: Int = 200, _ json: String) {
        lock.withLock { responses[endpoint] = (status, json) }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url!
        let endpoint = url.lastPathComponent
        let (status, json) = lock.withLock {
            requests.append(url)
            return responses[endpoint] ?? (404, "")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(json.utf8), response)
    }

    func query(_ index: Int = 0) -> [String: [String]] {
        let items = URLComponents(url: lock.withLock { requests[index] }, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(grouping: items, by: \.name).mapValues { $0.compactMap(\.value) }
    }
}

private func makeClient(_ transport: StubTransport) -> SubsonicClient {
    SubsonicClient(baseURL: URL(string: "https://music.example.org")!,
                   credentials: SubsonicCredentials(username: "listener", password: "sesame", salt: "c19b2d"),
                   transport: transport)
}

private func ok(_ body: String) -> String {
    #"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.65.0","openSubsonic":true\#(body.isEmpty ? "" : ",")\#(body)}}"#
}

@Suite struct SubsonicClientTests {
    @Test func tokenFollowsSubsonicSaltedMD5() {
        let credentials = SubsonicCredentials(username: "listener", password: "sesame", salt: "c19b2d")
        #expect(credentials.token == "26719a1196d2a940705a59634eb18eab")
        #expect(SubsonicCredentials.randomSalt().count == 12)
    }

    @Test func normalizesServerAddresses() {
        #expect(SubsonicClient.normalizedBaseURL(from: " music.example.org/ ")?.absoluteString == "https://music.example.org")
        #expect(SubsonicClient.normalizedBaseURL(from: "http://192.168.1.20:4533/rest")?.absoluteString == "http://192.168.1.20:4533")
        #expect(SubsonicClient.normalizedBaseURL(from: "https://example.org/music/app")?.absoluteString == "https://example.org/music")
        #expect(SubsonicClient.normalizedBaseURL(from: "ftp://example.org") == nil)
        #expect(SubsonicClient.normalizedBaseURL(from: "   ") == nil)
    }

    @Test func keepsBookmarks() async throws {
        let transport = StubTransport()
        transport.stub("getBookmarks", ok(#""bookmarks":{"bookmark":[{"entry":{"id":"s1","title":"One"},"position":5,"comment":"Here"},{"entry":{"id":"s2"},"position":0}]}"#))
        transport.stub("createBookmark", ok(""))
        transport.stub("deleteBookmark", ok(""))
        let client = makeClient(transport)
        #expect(try await client.bookmarks() == [SongBookmark(songID: "s1", comment: "Here"), SongBookmark(songID: "s2", comment: "")])
        try await client.saveBookmark(songID: "s3", comment: #"{"a+b":1}"#)
        try await client.deleteBookmark(songID: "s3")
        let made = transport.query(1)
        #expect(made["id"] == ["s3"] && made["position"] == ["0"] && made["comment"] == [#"{"a+b":1}"#])
        #expect(transport.query(2)["id"] == ["s3"])
    }

    @Test func requestsCarryAuthenticationWithoutPassword() async throws {
        let transport = StubTransport()
        transport.stub("ping", ok(""))
        let info = try await makeClient(transport).ping()
        #expect(info.serverVersion == "0.65.0")
        #expect(info.openSubsonic)
        let query = transport.query()
        #expect(query["u"] == ["listener"])
        #expect(query["t"] == ["26719a1196d2a940705a59634eb18eab"])
        #expect(query["s"] == ["c19b2d"])
        #expect(query["f"] == ["json"])
        #expect(query["p"] == nil)
        #expect(transport.requests[0].path == "/rest/ping")
    }

    @Test func mapsServerErrors() async {
        let transport = StubTransport()
        transport.stub("ping", #"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":40,"message":"Wrong username or password"}}}"#)
        await #expect(throws: SubsonicError.wrongCredentials) { try await makeClient(transport).ping() }
        transport.stub("ping", "<html>Not here</html>")
        await #expect(throws: SubsonicError.notSubsonic) { try await makeClient(transport).ping() }
        transport.stub("ping", status: 502, "")
        await #expect(throws: SubsonicError.http(502)) { try await makeClient(transport).ping() }
    }

    @Test func decodesArtistsAcrossIndexes() async throws {
        let transport = StubTransport()
        transport.stub("getArtists", ok(#""artists":{"ignoredArticles":"The","index":[{"name":"A","artist":[{"id":"a1","name":"Ardesia","albumCount":3,"coverArt":"ar-a1"}]},{"name":"B"},{"name":"M","artist":[{"id":"m1","name":"Mgiełka","albumCount":2}]}]}"#))
        let artists = try await makeClient(transport).artists()
        #expect(artists.map(\.name) == ["Ardesia", "Mgiełka"])
        #expect(artists[0].albumCount == 3)
    }

    @Test func decodesAlbumWithSongsAndNanosecondDates() async throws {
        let transport = StubTransport()
        transport.stub("getAlbum", ok(#""album":{"id":"al1","name":"Kelp","artist":"Ardesia","artistId":"a1","coverArt":"al-al1","songCount":2,"duration":600,"created":"2024-03-10T02:19:35.784818075Z","year":2016,"song":[{"id":"s1","title":"Kelp","album":"Kelp","albumId":"al1","artist":"Ardesia","track":1,"discNumber":1,"duration":548,"suffix":"flac","size":61234567,"starred":"2025-01-02T10:00:00Z"},{"id":"s2","title":"Estuary","track":2,"duration":52,"suffix":"opus"}]}"#))
        let detail = try await makeClient(transport).album(id: "al1")
        #expect(detail.album.name == "Kelp")
        #expect(detail.album.created != nil)
        #expect(detail.songs.map(\.title) == ["Kelp", "Estuary"])
        #expect(detail.songs[0].size == 61_234_567)
        #expect(detail.songs[0].starred != nil)
        #expect(transport.query()["id"] == ["al1"])
    }

    @Test func emptyAlbumListDecodesToEmptyArray() async throws {
        let transport = StubTransport()
        transport.stub("getAlbumList2", ok(#""albumList2":{}"#))
        let albums = try await makeClient(transport).albums(.newest, size: 20, offset: 40)
        #expect(albums.isEmpty)
        let query = transport.query()
        #expect(query["type"] == ["newest"])
        #expect(query["size"] == ["20"])
        #expect(query["offset"] == ["40"])
    }

    @Test func allAlbumsWalksPagesUntilShortPage() async throws {
        let transport = PagingTransport(total: 5)
        let client = SubsonicClient(baseURL: URL(string: "https://music.example.org")!,
                                    credentials: SubsonicCredentials(username: "u", password: "p", salt: "s"),
                                    transport: transport)
        let albums = try await client.allAlbums(pageSize: 2)
        #expect(albums.map(\.id) == ["0", "1", "2", "3", "4"])
    }

    @Test func playlistEditsUseSubsonicParameters() async throws {
        let transport = StubTransport()
        transport.stub("updatePlaylist", ok(""))
        transport.stub("createPlaylist", ok(#""playlist":{"id":"p9","name":"Notte","songCount":2,"entry":[{"id":"s1","title":"One"},{"id":"s2","title":"Two"}]}"#))
        let client = makeClient(transport)
        try await client.updatePlaylist(id: "p1", name: "Viaggio", adding: ["s3", "s4"], removingIndexes: [0, 2])
        var query = transport.query(0)
        #expect(query["playlistId"] == ["p1"])
        #expect(query["name"] == ["Viaggio"])
        #expect(query["songIdToAdd"] == ["s3", "s4"])
        #expect(query["songIndexToRemove"] == ["0", "2"])
        let created = try await client.createPlaylist(name: "Notte", songIDs: ["s1", "s2"])
        #expect(created?.id == "p9")
        query = transport.query(1)
        #expect(query["name"] == ["Notte"])
        #expect(query["songId"] == ["s1", "s2"])
        try await client.replacePlaylistSongs(id: "p9", songIDs: ["s2", "s1"])
        query = transport.query(2)
        #expect(query["playlistId"] == ["p9"])
        #expect(query["songId"] == ["s2", "s1"])
        #expect(query["name"] == nil)
    }

    @Test func starTargetsUseDistinctParameters() async throws {
        let transport = StubTransport()
        transport.stub("star", ok(""))
        transport.stub("unstar", ok(""))
        let client = makeClient(transport)
        try await client.setStarred(true, .song("s1"))
        try await client.setStarred(true, .album("al1"))
        try await client.setStarred(false, .artist("a1"))
        #expect(transport.query(0)["id"] == ["s1"])
        #expect(transport.query(1)["albumId"] == ["al1"])
        #expect(transport.query(2)["artistId"] == ["a1"])
        #expect(transport.requests[2].lastPathComponent == "unstar")
    }

    @Test func knowsWhichSongsHaveToBeConverted() {
        let client = SubsonicClient(baseURL: URL(string: "https://music.example.org")!, credentials: .init(username: "u", token: "t", salt: "s"))
        #expect(!client.mustConvert(Song(id: "1", title: "Flac", bitRate: 900, suffix: "flac"), quality: .original))
        #expect(client.mustConvert(Song(id: "1", title: "Flac", bitRate: 900, suffix: "flac"), quality: .low))
        #expect(client.mustConvert(Song(id: "2", title: "Opus", bitRate: 96, suffix: "opus"), quality: .original))
        #expect(!client.mustConvert(Song(id: "3", title: "Small", bitRate: 128, suffix: "mp3"), quality: .low))
        #expect(client.mustConvert(Song(id: "4", title: "Large", bitRate: 320, suffix: "mp3"), quality: .low))
    }

    @Test func streamURLKeepsOriginalsAndTranscodesWhatAppleCannotPlay() {
        let client = makeClient(StubTransport())
        let flac = Song(id: "s1", title: "Flac", suffix: "flac")
        let opus = Song(id: "s2", title: "Opus", suffix: "opus")
        func query(_ url: URL) -> [String: String] {
            Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        }
        let original = query(client.streamURL(for: flac, quality: .original))
        #expect(original["format"] == "raw")
        #expect(original["maxBitRate"] == nil)
        let converted = query(client.streamURL(for: opus, quality: .original))
        #expect(converted["format"] == "mp3")
        #expect(converted["maxBitRate"] == "320")
        let limited = query(client.streamURL(for: flac, quality: .medium))
        #expect(limited["format"] == "mp3")
        #expect(limited["maxBitRate"] == "192")
        #expect(client.storedFileExtension(for: flac, quality: .original) == "flac")
        #expect(client.storedFileExtension(for: opus, quality: .original) == "mp3")
        #expect(client.storedFileExtension(for: flac, quality: .low) == "mp3")
    }

    @Test func plusSignsInQueriesSurviveEncoding() {
        let url = makeClient(StubTransport()).url("search3", [URLQueryItem(name: "query", value: "a+b c")])
        #expect(url.absoluteString.contains("query=a%2Bb%20c"))
    }

    @Test func structuredLyricsPreferSyncedVariant() async throws {
        let transport = StubTransport()
        transport.stub("getLyricsBySongId", ok(#""lyricsList":{"structuredLyrics":[{"lang":"eng","synced":false,"line":[{"value":"plain one"}]},{"lang":"eng","synced":true,"offset":-500,"line":[{"start":1000,"value":"first"},{"start":4500,"value":"second"}]}]}"#))
        let lyrics = try #require(try await makeClient(transport).lyrics(songID: "s1"))
        #expect(lyrics.isSynced)
        #expect(lyrics.lines.map(\.text) == ["first", "second"])
        #expect(lyrics.lines[0].start == 0.5)
        #expect(lyrics.lines[1].start == 4.0)
        transport.stub("getLyricsBySongId", ok(#""lyricsList":{}"#))
        #expect(try await makeClient(transport).lyrics(songID: "s1") == nil)
    }
}

final class PagingTransport: HTTPTransport, @unchecked Sendable {
    let total: Int

    init(total: Int) {
        self.total = total
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let size = Int(items.first { $0.name == "size" }?.value ?? "") ?? 0
        let offset = Int(items.first { $0.name == "offset" }?.value ?? "") ?? 0
        let albums = (offset..<min(offset + size, total)).map { #"{"id":"\#($0)","name":"Album \#($0)"}"# }.joined(separator: ",")
        let json = #"{"subsonic-response":{"status":"ok","version":"1.16.1","albumList2":{"album":[\#(albums)]}}}"#
        return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
