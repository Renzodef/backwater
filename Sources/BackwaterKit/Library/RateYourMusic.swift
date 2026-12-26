import Foundation

/// Rate Your Music has the ratings and reviews of an album, and answers no app. So the app only leads to its pages.
public enum RateYourMusic {
    public enum Subject: Hashable, Sendable {
        /// With the identifier of MusicBrainz from the tags, or some albums to tell the artist from others of the same name.
        case artist(String, id: String? = nil, albums: [String] = [])
        /// With the identifier of any of its editions.
        case album(String, artist: String?, id: String? = nil)
    }

    /// What MusicBrainz said about the page of an artist or an album.
    public struct Page: Codable, Hashable, Sendable {
        public static let lifetime: TimeInterval = 30 * 86_400

        /// Nil when nobody has added it there yet.
        public var url: URL?
        public var asked: Date

        public init(url: URL?, asked: Date = Date()) {
            self.url = url
            self.asked = asked
        }

        public func isFresh(at now: Date = Date()) -> Bool { now.timeIntervalSince(asked) < Self.lifetime }
    }

    /// The results of the site for this name, which always lead somewhere.
    public static func search(for subject: Subject) -> URL? {
        let (text, kind) = switch subject {
        case .artist(let artist, _, _): (artist, "a")
        case .album(let album, let artist, _): ([artist.flatMap(credited), withoutEdition(album)].compactMap(\.self).joined(separator: " "), "l")
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return URL(string: "https://rateyourmusic.com/search?searchterm=\(escaped(text))&searchtype=\(kind)")
    }

    /// The links of an album may also lead to its artist, and those of an artist to a list of someone.
    static func page(of subject: Subject, among links: [String]) -> URL? {
        let folder = if case .album = subject { "release" } else { "artist" }
        for var parts in links.compactMap({ URLComponents(string: $0) }) {
            guard ["https", "http"].contains(parts.scheme?.lowercased()), let host = parts.host?.lowercased(),
                  host == "rateyourmusic.com" || host.hasSuffix(".rateyourmusic.com"), parts.path.hasPrefix("/\(folder)/") else { continue }
            parts.scheme = "https"
            return parts.url
        }
        return nil
    }

    /// An album by many is filed under its own name.
    static func credited(_ artist: String) -> String? {
        ["various artists", "various", "va", "artisti vari", "unknown artist", "[unknown artist]"].contains(artist.lowercased()) ? nil : artist
    }

    /// "Low Tide (Deluxe Edition)" is filed as "Low Tide". Other remarks belong to the name.
    static func withoutEdition(_ album: String) -> String {
        let edition = #/\s*[\(\[][^\(\)\[\]]*\b(?:edition|remaster(?:ed)?|deluxe|reissue|expanded|bonus|anniversary|explicit|dis[ck]\s*\d+|cd\s*\d+)\b[^\(\)\[\]]*[\)\]]/#.ignoresCase()
        let short = album.replacing(edition, with: "").trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? album : short
    }

    /// Only letters and digits stay as they are, so that no name can change what the address means.
    private static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }
}

/// The addresses come from MusicBrainz, where people collect them. It gets the identifier from the tags,
/// or the names when there is none.
extension ListenBrainz {
    private static let service = URL(string: "https://musicbrainz.org/ws/2/")!
    /// More names would not make an artist easier to tell from another.
    private static let namedAlbums = 10

    /// Nil when MusicBrainz does not know the artist or album for sure, or does not answer.
    public func page(of subject: RateYourMusic.Subject) async -> RateYourMusic.Page? {
        guard let links = await links(of: subject) else { return nil }
        return RateYourMusic.Page(url: RateYourMusic.page(of: subject, among: links))
    }

    private func links(of subject: RateYourMusic.Subject) async -> [String]? {
        switch subject {
        case .artist(let name, let id, let albums):
            guard let id = await identifier(id, orArtist: name, with: albums) else { return nil }
            return await lookUp("artist/\(id)", ["inc": "url-rels"], as: Entry.self)?.links
        case .album(let name, let artist, let id):
            if let id = Self.valid(id),
               let edition = await lookUp("release/\(id)", ["inc": "release-groups+url-rels+release-group-level-rels"], as: Edition.self) {
                return edition.album.links + edition.links
            }
            guard let artist = artist.flatMap(RateYourMusic.credited), let id = await identifier(ofAlbum: name, by: artist) else { return nil }
            return await lookUp("release-group/\(id)", ["inc": "url-rels"], as: Entry.self)?.links
        }
    }

    private func identifier(_ id: String?, orArtist name: String, with albums: [String]) async -> String? {
        if let id = Self.valid(id) { return id }
        // Many artists share a name, but not their albums.
        let titles = Set(albums.map(RateYourMusic.withoutEdition)).sorted().prefix(Self.namedAlbums)
        guard !titles.isEmpty else { return nil }
        let query = "artist:\(Self.quoted(name)) AND (\(titles.map { "releasegroup:\(Self.quoted($0))" }.joined(separator: " OR ")))"
        let found = await lookUp("release-group", ["query": query, "limit": "10"], as: Albums.self)?.albums ?? []
        return found.lazy.filter { album in titles.contains { Self.isSame($0, album.title) } }
            .flatMap(\.credits).first { Self.isSame($0.name, name) || Self.isSame($0.artist.name, name) }?.artist.id
    }

    private func identifier(ofAlbum name: String, by artist: String) async -> String? {
        let title = RateYourMusic.withoutEdition(name)
        let query = "releasegroup:\(Self.quoted(title)) AND artist:\(Self.quoted(artist))"
        let found = await lookUp("release-group", ["query": query, "limit": "10"], as: Albums.self)?.albums ?? []
        return found.first { album in
            Self.isSame(album.title, title) && (Self.isSame(album.credits.map(\.name).joined(separator: " "), artist)
                || album.credits.contains { Self.isSame($0.name, artist) || Self.isSame($0.artist.name, artist) })
        }?.id
    }

    private func lookUp<Response: Decodable>(_ path: String, _ query: KeyValuePairs<String, String>, as type: Response.Type) async -> Response? {
        let items = query.map { URLQueryItem(name: $0.key, value: $0.value) } + [URLQueryItem(name: "fmt", value: "json")]
        return await ask(URLRequest(url: Self.service.appending(path: path).appending(queryItems: items)), at: Self.service, as: type)
    }

    private static func valid(_ id: String?) -> String? {
        id.flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
    }

    private static func isSame(_ one: String, _ other: String) -> Bool {
        let (one, other) = (SongNames.words(one), SongNames.words(other))
        return !one.isEmpty && one == other
    }

    private struct Relation: Decodable {
        struct Address: Decodable { var resource: String }
        var url: Address?
        var ended: Bool?

        /// Without those that lead nowhere any more.
        static func links(_ relations: [Relation]?) -> [String] {
            (relations ?? []).filter { $0.ended != true }.compactMap { $0.url?.resource }
        }
    }

    private struct Entry: Decodable {
        var relations: [Relation]?
        var links: [String] { Relation.links(relations) }
    }

    private struct Edition: Decodable {
        var album: Entry
        var relations: [Relation]?
        var links: [String] { Relation.links(relations) }

        enum CodingKeys: String, CodingKey { case relations, album = "release-group" }
    }

    private struct Albums: Decodable {
        struct Album: Decodable {
            var id: String
            var title: String
            var credits: [Credit]

            enum CodingKeys: String, CodingKey { case id, title, credits = "artist-credit" }
        }
        struct Credit: Decodable {
            struct Artist: Decodable {
                var id: String
                var name: String
            }
            var name: String
            var artist: Artist
        }
        var albums: [Album]

        enum CodingKeys: String, CodingKey { case albums = "release-groups" }
    }
}
