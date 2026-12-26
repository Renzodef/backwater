import Foundation

/// What MusicBrainz knows of an artist or an album: its own identifier, and the addresses of its pages on other sites.
public struct MusicPages: Codable, Hashable, Sendable {
    public static let lifetime: TimeInterval = 30 * 86_400

    /// Of the artist, or of the album in all its editions.
    public var id: String
    /// The best ones first.
    public var links: [String]
    /// False while only one edition of an album was looked at.
    public var isComplete: Bool
    public var asked: Date

    public init(id: String, links: [String], isComplete: Bool, asked: Date = Date()) {
        self.id = id
        self.links = links
        self.isComplete = isComplete
        self.asked = asked
    }

    public func isFresh(at now: Date = Date()) -> Bool { now.timeIntervalSince(asked) < Self.lifetime }
}

extension MusicSite {
    public enum Page: Hashable, Sendable {
        case known(URL)
        /// Leads to the page when there is one. Only asking tells.
        case toCheck(URL)
    }

    /// The page of the artist or album on this site. Nil when MusicBrainz has none, and then a search is the way.
    public func page(of subject: Subject, in pages: MusicPages, locale: Locale = .current) -> Page? {
        let isAlbum = if case .album = subject { true } else { false }
        guard !isAlbum || knowsAlbums, UUID(uuidString: pages.id) != nil else { return nil }
        let links = pages.links.compactMap(URL.init(string:))
        switch self {
        case .musicBrainz:
            return URL(string: "https://musicbrainz.org/\(isAlbum ? "release-group" : "artist")/\(pages.id)").map(Page.known)
        case .listenBrainz:
            return URL(string: "https://listenbrainz.org/\(isAlbum ? "album" : "artist")/\(pages.id)/").map(Page.known)
        case .wikipedia:
            // Wikidata knows the article in every language, and leads to the first of these that exists.
            guard let item = links.first(where: { $0.isOn("wikidata.org") })?.lastPathComponent, item.wholeMatch(of: #/Q\d+/#) != nil else { return nil }
            let language = Self.wikipedia(for: locale)
            let wikis = (language == "en" ? ["en"] : [language, "en"]).map { "\($0)wiki" }.joined(separator: ",")
            return URL(string: "https://www.wikidata.org/wiki/Special:GoToLinkedPage/\(wikis)/\(item)").map(Page.toCheck)
        default:
            // Discogs has a page for the album and one for each edition.
            let found = links.filter { isPage($0, isAlbum: isAlbum) }
            guard let link = found.first(where: { $0.pathComponents.contains("master") }) ?? found.first else { return nil }
            return secured(link, locale: locale).map(Page.known)
        }
    }

    /// Whether the address is on this site.
    public func owns(_ url: URL) -> Bool {
        guard let host else { return false }
        return url.isOn(host) && !(self == .youTube && url.isOn("music.youtube.com"))
    }

    private var host: String? {
        switch self {
        case .rateYourMusic: "rateyourmusic.com"
        case .albumOfTheYear: "albumoftheyear.org"
        case .allMusic: "allmusic.com"
        case .discogs: "discogs.com"
        case .lastFM: "last.fm"
        case .listenBrainz: "listenbrainz.org"
        case .musicBrainz: "musicbrainz.org"
        case .metalArchives: "metal-archives.com"
        case .genius: "genius.com"
        case .whoSampled: "whosampled.com"
        case .wikipedia: "wikipedia.org"
        case .setlistFM: "setlist.fm"
        case .songkick: "songkick.com"
        case .bandcamp: "bandcamp.com"
        case .qobuz: "qobuz.com"
        case .appleMusic: "music.apple.com"
        case .spotify: "open.spotify.com"
        case .tidal: "tidal.com"
        case .deezer: "deezer.com"
        case .youTubeMusic: "music.youtube.com"
        case .youTube: "youtube.com"
        case .soundCloud: "soundcloud.com"
        }
    }

    /// The links of an album may also lead to one of its songs or to a shop, and those of an artist to a single album.
    private func isPage(_ url: URL, isAlbum: Bool) -> Bool {
        guard owns(url) else { return false }
        let path = url.pathComponents.filter { $0 != "/" }
        func has(_ artist: Set<String>, _ album: Set<String>) -> Bool { !(isAlbum ? album : artist).isDisjoint(with: path.dropLast()) }
        return switch self {
        case .rateYourMusic: has(["artist"], ["release"])
        case .discogs: has(["artist"], ["master", "release"])
        case .lastFM: path.first == "music" && path.count == (isAlbum ? 3 : 2)
        case .metalArchives: has(["band", "bands"], ["albums", "release"])
        case .genius: has(["artists"], ["albums"])
        case .whoSampled: path.count == 1
        case .setlistFM: has(["setlists"], [])
        case .songkick: has(["artists"], [])
        case .bandcamp: isAlbum ? path.first == "album" : path.isEmpty
        case .qobuz: has(["artist", "interpreter"], ["album"])
        case .youTubeMusic: has(["channel", "browse"], ["browse"]) || isAlbum && path == ["playlist"]
        case .youTube: isAlbum ? path == ["playlist"] : path.first?.hasPrefix("@") == true || has(["channel", "user", "c"], [])
        case .soundCloud: isAlbum ? path.dropFirst().first == "sets" : path.count == 1
        case .albumOfTheYear, .allMusic, .appleMusic, .spotify, .tidal, .deezer: has(["artist"], ["album"])
        case .listenBrainz, .musicBrainz, .wikipedia: false
        }
    }

    private func secured(_ url: URL, locale: Locale) -> URL? {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = "https"
        // The numbers of Apple Music are the same in every country, and a shop abroad cannot play.
        if self == .appleMusic, let country = locale.region?.identifier.lowercased(), country.wholeMatch(of: #/[a-z]{2}/#) != nil,
           let path = parts?.path {
            parts?.path = path.replacing(#/^\/[a-z]{2}\//#, with: "/\(country)/")
        }
        return parts?.url
    }
}

private extension URL {
    func isOn(_ domain: String) -> Bool {
        guard ["https", "http"].contains(scheme?.lowercased()), let host = host()?.lowercased() else { return false }
        return host == domain || host.hasSuffix(".\(domain)")
    }
}

/// The addresses of other sites come from MusicBrainz, where people collect them. It gets the identifier from the tags,
/// or the names when there is none.
extension ListenBrainz {
    private static let service = URL(string: "https://musicbrainz.org/ws/2/")!
    /// More names would not make an artist easier to tell from another.
    private static let namedAlbums = 10

    /// Nil when nobody knows it for sure, or nobody answers.
    public func pages(of subject: MusicSite.Subject) async -> MusicPages? {
        switch subject {
        case .artist(let name, let id, let albums):
            guard let id = await identifier(id, orArtist: name, with: albums),
                  let artist = await lookUp("artist/\(id)", ["inc": "url-rels"], as: Entry.self) else { return nil }
            return MusicPages(id: artist.id, links: artist.links, isComplete: true)
        case .album(let name, let artist, let id):
            if let id = Self.valid(id),
               let edition = await lookUp("release/\(id)", ["inc": "release-groups+url-rels+release-group-level-rels"], as: Edition.self) {
                return MusicPages(id: edition.album.id, links: edition.album.links + edition.links, isComplete: false)
            }
            guard let artist = artist.flatMap(MusicSite.credited), let id = await identifier(ofAlbum: name, by: artist) else { return nil }
            return await withAllEditions(MusicPages(id: id, links: [], isComplete: false))
        }
    }

    /// A shop is often listed with one edition only.
    public func withAllEditions(_ pages: MusicPages) async -> MusicPages? {
        guard let editions = await lookUp("release", ["release-group": pages.id, "inc": "release-groups+url-rels+release-group-level-rels", "limit": "100"],
                                          as: Editions.self)?.releases else { return nil }
        var links: [String] = []
        for link in (editions.first?.album.links ?? []) + pages.links + editions.flatMap(\.links) where !links.contains(link) { links.append(link) }
        return MusicPages(id: pages.id, links: links, isComplete: true)
    }

    /// Where the address leads, without loading what is there.
    public func destination(of url: URL) async -> URL? {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await transport.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return response.url
    }

    private func identifier(_ id: String?, orArtist name: String, with albums: [String]) async -> String? {
        if let id = Self.valid(id) { return id }
        // Many artists share a name, but not their albums.
        let titles = Set(albums.map(MusicSite.withoutEdition)).sorted().prefix(Self.namedAlbums)
        guard !titles.isEmpty else { return nil }
        let query = "artist:\(Self.quoted(name)) AND (\(titles.map { "releasegroup:\(Self.quoted($0))" }.joined(separator: " OR ")))"
        let found = await lookUp("release-group", ["query": query, "limit": "10"], as: Albums.self)?.albums ?? []
        return found.lazy.filter { album in titles.contains { Self.isSame($0, album.title) } }
            .flatMap(\.credits).first { Self.isSame($0.name, name) || Self.isSame($0.artist.name, name) }?.artist.id
    }

    private func identifier(ofAlbum name: String, by artist: String) async -> String? {
        let title = MusicSite.withoutEdition(name)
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
        var id: String
        var relations: [Relation]?
        var links: [String] { Relation.links(relations) }
    }

    private struct Edition: Decodable {
        var album: Entry
        var relations: [Relation]?
        var links: [String] { Relation.links(relations) }

        enum CodingKeys: String, CodingKey { case relations, album = "release-group" }
    }

    private struct Editions: Decodable { var releases: [Edition] }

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
