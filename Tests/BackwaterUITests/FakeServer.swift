import CoreGraphics
import Foundation
import ImageIO
import Network
import UniformTypeIdentifiers

/// A tiny server on this Mac with one artist, two albums and silent songs, so the app can be tested end to end.
final class FakeServer: @unchecked Sendable {
    struct State {
        var starredSongs: Set<String> = []
        /// When each song got its heart. The last one is the newest.
        var heartOrder: [String] = []
        var coverShade = 0.2
        var albums = ["a1", "a2"]
        var token: String?
        var songSeconds = 2.0
        var songsPerAlbum = 2
        /// How many the list of albums counts beside them, as Navidrome does with files that were replaced.
        var replacedSongs = 0
        /// Albums whose files were replaced. Their songs have other numbers, and the old ones are refused.
        var renewedAlbums: Set<String> = []
        /// Sent for every song instead of silence.
        var songFile: Data?
        /// Like a server that converts while it sends: no length, and always from the start.
        var sendsWhileConverting = false
        /// How many of the next songs stop in the middle.
        var connectionsToCut = 0
        var bytesPerSecond: Int?
        /// Whether the files name their MusicBrainz recording. Navidrome sends an empty text when they do not.
        var isTagged = false
        /// Albums without these names although the others have them.
        var untagged: Set<String> = []
        var isDown = false
        /// Albums played on some device, by the time of the last play.
        var played: [String: String] = [:]
        /// The picture of the artist. Navidrome leaves it out when it knows there is none.
        var artistCover: String?
        /// The words of every song. A line without a time makes all of them plain text.
        var lyrics: [(start: Int?, text: String)] = [(0, "First"), (1000, "Second")]
        /// Seconds to wait before answering, by endpoint.
        var delays: [String: Double] = [:]
        /// Like a server without ffmpeg: a converted song is answered with an error.
        var cannotConvert = false
        /// Like a server that already converts as many songs as it may.
        var isBusyConverting = false
        /// Covers answered at the same time. More than these are refused, like Navidrome does.
        var coverLimit = Int.max
        /// How many of the next cover requests are refused.
        var coversToRefuse = 0
        var openCovers = 0
        /// Like a gate that only lets through who knows this header. Everyone else gets a page to sign in.
        var gate: (name: String, value: String)?
        /// Sends everything on to another server.
        var movedTo: String?
        /// The headers of the last request, in small letters.
        var lastHeaders: [String: String] = [:]
        /// Like a gate whose server is down.
        var isGateAlone = false
        /// Endpoints that drop the connection.
        var broken: Set<String> = []
        var requests: [String: Int] = [:]
        /// What goes with every song. Like a server without such an answer when nil.
        var similarSongs: [String]? = []
        /// What was asked for, by endpoint.
        var questions: [String: [[String: String]]] = [:]
        /// The queue that some device saved last.
        var savedQueue: (ids: [String], current: String, position: Int, client: String)?
        var bookmarkComments: [String] = []
        var randomSongs = ["a11"]
        /// Someone else sings on every song, as on a compilation.
        var hasGuests = false
        /// Bookmarks that the app made, by song.
        var savedBookmarks: [String: String] = [:]
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-server")
    private let lock = NSLock()
    private var state = State()

    var url: String { "http://127.0.0.1:\(listener.port!.rawValue)" }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    deinit { listener.cancel() }

    func update(_ change: (inout State) -> Void) { lock.withLock { change(&state) } }
    var savedPosition: Int { lock.withLock { state.savedQueue?.position ?? -1 } }
    var savedClient: String { lock.withLock { state.savedQueue?.client ?? "" } }
    /// The value of one parameter in every request so far.
    func asked(_ endpoint: String, _ name: String = "id") -> [String] { lock.withLock { (state.questions[endpoint] ?? []).compactMap { $0[name] } } }
    var lastHeaders: [String: String] { lock.withLock { state.lastHeaders } }
    var savedBookmarks: [String: String] { lock.withLock { state.savedBookmarks } }
    func count(_ endpoint: String) -> Int { lock.withLock { state.requests[endpoint] ?? 0 } }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self, let data, let lines = String(data: data, encoding: .utf8)?.components(separatedBy: "\r\n"), let line = lines.first,
                  let target = line.split(separator: " ").dropFirst().first,
                  let parts = URLComponents(string: String(target)) else { return connection.cancel() }
            let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
            let ids = (parts.queryItems ?? []).filter { $0.name == "id" }.compactMap(\.value)
            let endpoint = parts.path.replacingOccurrences(of: "/rest/", with: "")
            let isCover = endpoint == "getCoverArt"
            let headers = Dictionary(lines.dropFirst().compactMap { line -> (String, String)? in
                let parts = line.split(separator: ":", maxSplits: 1)
                return parts.count == 2 ? (parts[0].lowercased(), parts[1].trimmingCharacters(in: .whitespaces)) : nil
            }) { first, _ in first }
            let (snapshot, isRefused) = lock.withLock {
                self.state.requests[endpoint, default: 0] += 1
                self.state.questions[endpoint, default: []].append(query)
                self.state.lastHeaders = headers
                guard isCover else { return (self.state, false) }
                self.state.openCovers += 1
                let isRefused = self.state.openCovers > self.state.coverLimit || self.state.coversToRefuse > 0
                self.state.coversToRefuse = max(0, self.state.coversToRefuse - 1)
                return (self.state, isRefused)
            }
            if snapshot.isDown || snapshot.broken.contains(endpoint) { return connection.cancel() }
            if endpoint == "savePlayQueue" {
                // Without songs there is no queue any more, as in Navidrome.
                update { $0.savedQueue = ids.isEmpty ? nil : (ids, query["current"] ?? "", Int(query["position"] ?? "") ?? 0, query["c"] ?? "") }
            }
            var (type, body) = answer(endpoint, query, snapshot)
            var status = "200 OK"
            if let gate = snapshot.gate, headers[gate.name.lowercased()] != gate.value { (type, body) = ("text/html", Data("<html>Sign in</html>".utf8)) }
            if let place = snapshot.movedTo { status = "302 Found\r\nLocation: \(place)\(target)" }
            if isRefused || (snapshot.isBusyConverting && endpoint == "stream" && query["format"] == "mp3") { (status, type, body) = ("429 Too Many Requests", "text/plain", Data()) }
            if snapshot.isGateAlone { (status, type, body) = ("502 Bad Gateway", "text/html", Data("<html>Bad gateway</html>".utf8)) }
            let isPlain = endpoint == "stream" && snapshot.sendsWhileConverting
            if !isPlain, let range = lines.first(where: { $0.lowercased().hasPrefix("range: bytes=") })?.dropFirst(13).split(separator: "-"),
               let start = range.first.flatMap({ Int($0) }), start < body.count {
                let end = min(range.count > 1 ? Int(range[1]) ?? body.count - 1 : body.count - 1, body.count - 1)
                status = "206 Partial Content\r\nContent-Range: bytes \(start)-\(end)/\(body.count)"
                body = body.subdata(in: start..<(end + 1))
            }
            let length = isPlain ? "" : "Accept-Ranges: bytes\r\nContent-Length: \(body.count)\r\n"
            let head = "HTTP/1.1 \(status)\r\n\(length)Content-Type: \(type)\r\nConnection: close\r\n\r\n"
            if endpoint == "stream", snapshot.connectionsToCut > 0 {
                update { $0.connectionsToCut -= 1 }
                connection.send(content: Data(head.utf8) + body.prefix(body.count / 2), completion: .contentProcessed { [weak self] _ in
                    // Closed at once, what was sent could get lost too.
                    self?.queue.asyncAfter(deadline: .now() + 0.05) { connection.cancel() }
                })
                return
            }
            if endpoint == "stream", let speed = snapshot.bytesPerSecond {
                connection.send(content: Data(head.utf8), completion: .contentProcessed { [weak self] _ in self?.send(body[...], over: connection, speed: speed) })
                return
            }
            queue.asyncAfter(deadline: .now() + (snapshot.delays[endpoint] ?? 0)) { [weak self] in
                if isCover { self?.update { $0.openCovers -= 1 } }
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func send(_ body: Data.SubSequence, over connection: NWConnection, speed: Int) {
        guard !body.isEmpty else { return connection.cancel() }
        connection.send(content: Data(body.prefix(speed / 20)), completion: .contentProcessed { [weak self] error in
            guard error == nil else { return connection.cancel() }
            self?.queue.asyncAfter(deadline: .now() + 0.05) { self?.send(body.dropFirst(speed / 20), over: connection, speed: speed) }
        })
    }

    private func song(_ id: String, seconds: Double = 2) -> [String: Any] {
        let hasGuests = lock.withLock { state.hasGuests }
        return ["id": id, "title": "Song \(id)", "album": "Album \(id.prefix(2))", "albumId": String(id.prefix(2)), "artistId": hasGuests ? "guest-\(id)" : "ar1",
                "artist": hasGuests ? "Guest \(id)" : "Artist", "coverArt": "cover-\(id.prefix(2))",
                "duration": Int(seconds), "suffix": "wav", "replayGain": ["trackGain": -6.0, "albumGain": -6.0]]
    }

    private func album(_ id: String) -> [String: Any] {
        var album: [String: Any] = ["id": id, "name": "Album \(id)", "artist": "Artist", "artistId": "ar1", "coverArt": "cover-\(id)",
                                    "songCount": lock.withLock { state.songsPerAlbum + state.replacedSongs }]
        if let played = lock.withLock({ state.played[id] }) { album["played"] = played }
        return album
    }

    private func answer(_ endpoint: String, _ query: [String: String], _ state: State) -> (String, Data) {
        if let token = state.token, query["t"] != token {
            return json(["status": "failed", "error": ["code": 40, "message": "Wrong username or password"]])
        }
        let id = query["id"] ?? ""
        if state.cannotConvert, endpoint == "stream", query["format"] == "mp3" {
            return json(["status": "failed", "error": ["code": 0, "message": "Internal Server Error: invalid argument"]])
        }
        if endpoint == "stream" || endpoint == "download", state.renewedAlbums.contains(String(id.prefix(2))), !id.hasSuffix("-new") {
            return json(["status": "failed", "error": ["code": 0, "message": "Internal Server Error"]])
        }
        switch endpoint {
        case "stream", "download": return state.songFile.map { ("audio/flac", $0) } ?? ("audio/wav", Self.silence(seconds: state.songSeconds))
        case "getCoverArt": return ("image/png", Self.cover(shade: state.coverShade))
        case "getArtists":
            var artist: [String: Any] = ["id": "ar1", "name": "Artist", "albumCount": 2]
            artist["coverArt"] = state.artistCover
            return json(["artists": ["index": [["name": "A", "artist": [artist]]]]])
        case "getArtist": return json(["artist": ["id": "ar1", "name": "Artist", "album": state.albums.map(album)]])
        case "getAlbumList2": return json(["albumList2": ["album": query["offset"] == "0" ? state.albums.map(album) : []]])
        case "getAlbum": return json(["album": album(id).merging(["song": (1...state.songsPerAlbum).map { number in
                song(id + "\(number)", seconds: state.songSeconds)
                    .merging(state.renewedAlbums.contains(id) ? ["id": id + "\(number)-new"] : [:]) { $1 }
                    .merging(["musicBrainzId": state.isTagged && !state.untagged.contains(id) ? "00000000-0000-4000-8000-0000000000\(id.suffix(1))\(number)" : ""]) { $1 }
                    .merging(state.played[id].map { ["played": $0, "playCount": 3] } ?? [:]) { $1 }
            }]) { $1 }])
        case "getStarred2":
            return json(["starred2": ["song": state.starredSongs.sorted().map { id in
                song(id).merging(["starred": String(format: "2026-12-20T10:00:%02dZ", state.heartOrder.firstIndex(of: id) ?? 0)]) { $1 }
            }]])
        case "search3":
            let found = ["11", "12", "21", "22"].filter { "song a\($0)".contains((query["query"] ?? "").lowercased()) }
            return json(["searchResult3": ["song": found.map { song("a" + $0) }]])
        case "getRandomSongs": return json(["randomSongs": ["song": state.randomSongs.map { song($0) }]])
        case "getSimilarSongs":
            guard let songs = state.similarSongs else { return json(["status": "failed", "error": ["code": 0, "message": "Not implemented"]]) }
            return json(["similarSongs": ["song": songs.map { song($0, seconds: state.songSeconds) }]])
        case "getPlayQueue":
            guard let saved = state.savedQueue else { return json([:]) }
            return json(["playQueue": ["entry": saved.ids.map { song($0, seconds: state.songSeconds) }, "current": saved.current, "position": saved.position,
                                       "username": "listener", "changed": Date().ISO8601Format(), "changedBy": saved.client]])
        case "getPlaylists": return json(["playlists": ["playlist": [Any]()]])
        case "getBookmarks":
            let bookmarks = state.bookmarkComments.map { ("a11", $0) } + state.savedBookmarks.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
            return json(["bookmarks": ["bookmark": bookmarks.map { ["entry": song($0.0), "position": 0, "comment": $0.1] }]])
        case "createBookmark": update { $0.savedBookmarks[id] = query["comment"] }
        case "deleteBookmark": update { $0.savedBookmarks[id] = nil }
        case "getSong": return json(["song": song(id, seconds: state.songSeconds)])
        case "star":
            update {
                if let id = query["id"] { $0.starredSongs.insert(id); $0.heartOrder.append(id) }
            }
        case "unstar":
            update {
                if let id = query["id"] { $0.starredSongs.remove(id) }
            }
        case "getLyricsBySongId":
            guard !state.lyrics.isEmpty else { return json(["lyricsList": [String: Any]()]) }
            let lines = state.lyrics.map { line in line.start.map { ["start": $0, "value": line.text] } ?? ["value": line.text] as [String: Any] }
            return json(["lyricsList": ["structuredLyrics": [["lang": "en", "synced": state.lyrics.allSatisfy { $0.start != nil }, "line": lines]]]])
        default: break
        }
        return json([:])
    }

    private func json(_ body: [String: Any]) -> (String, Data) {
        let response = ["status": "ok", "version": "1.16.1", "type": "navidrome", "serverVersion": "test", "openSubsonic": true].merging(body) { $1 }
        return ("application/json", (try? JSONSerialization.data(withJSONObject: ["subsonic-response": response])) ?? Data())
    }

    private static func silence(seconds: Double) -> Data {
        let samples = Int(8000 * seconds)
        var data = Data("RIFF".utf8)
        func append<Value: FixedWidthInteger>(_ value: Value) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(UInt32(36 + samples * 2))
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1)); append(UInt32(8000)); append(UInt32(16_000)); append(UInt16(2)); append(UInt16(16))
        data.append(Data("data".utf8))
        append(UInt32(samples * 2))
        data.append(Data(count: samples * 2))
        return data
    }

    private static func cover(shade: Double) -> Data {
        let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: shade, green: shade, blue: shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
