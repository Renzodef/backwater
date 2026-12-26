import Foundation

/// A site that says more about an artist or an album than a music server can. The app only finds the address,
/// and asks nobody before someone opens it.
public enum MusicSite: String, CaseIterable, Sendable {
    case rateYourMusic
    case albumOfTheYear
    case allMusic
    case discogs
    case lastFM
    case listenBrainz
    case musicBrainz
    case metalArchives
    case genius
    case whoSampled
    case wikipedia
    case setlistFM
    case songkick
    case bandcamp
    case qobuz
    case appleMusic
    case spotify
    case tidal
    case deezer
    case youTubeMusic
    case youTube
    case soundCloud

    /// Ratings, editions and habits: what a library of one's own does not know. The shops and the rest are a matter of taste.
    public static let suggested: Set<MusicSite> = [.rateYourMusic, .discogs, .lastFM]

    public enum Kind: CaseIterable, Sendable {
        case knowledge
        case concerts
        case listening

        public var sites: [MusicSite] { MusicSite.allCases.filter { $0.kind == self } }
    }

    public var kind: Kind {
        switch self {
        case .rateYourMusic, .albumOfTheYear, .allMusic, .discogs, .lastFM, .listenBrainz, .musicBrainz, .metalArchives, .genius, .whoSampled, .wikipedia: .knowledge
        case .setlistFM, .songkick: .concerts
        case .bandcamp, .qobuz, .appleMusic, .spotify, .tidal, .deezer, .youTubeMusic, .youTube, .soundCloud: .listening
        }
    }

    var knowsAlbums: Bool {
        switch self {
        case .whoSampled, .setlistFM, .songkick: false
        default: true
        }
    }

    public var name: String {
        switch self {
        case .rateYourMusic: "Rate Your Music"
        case .albumOfTheYear: "Album of the Year"
        case .allMusic: "AllMusic"
        case .discogs: "Discogs"
        case .lastFM: "Last.fm"
        case .listenBrainz: "ListenBrainz"
        case .musicBrainz: "MusicBrainz"
        case .metalArchives: "Metal Archives"
        case .genius: "Genius"
        case .whoSampled: "WhoSampled"
        case .wikipedia: "Wikipedia"
        case .setlistFM: "Setlist.fm"
        case .songkick: "Songkick"
        case .bandcamp: "Bandcamp"
        case .qobuz: "Qobuz"
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        case .tidal: "TIDAL"
        case .deezer: "Deezer"
        case .youTubeMusic: "YouTube Music"
        case .youTube: "YouTube"
        case .soundCloud: "SoundCloud"
        }
    }

    public enum Subject: Hashable, Sendable {
        /// With the identifier of MusicBrainz from the tags, or some albums to tell the artist from others of the same name.
        case artist(String, id: String? = nil, albums: [String] = [])
        /// With the identifier of any of its editions.
        case album(String, artist: String?, id: String? = nil)
    }

    /// The results of the site for this name, which always lead somewhere. Some sites know artists only.
    public func address(of subject: Subject, locale: Locale = .current) -> URL? {
        let isAlbum: Bool
        let text: String
        // Metal Archives looks for one name at a time.
        let name: String
        switch subject {
        case .artist(let artist, _, _):
            isAlbum = false
            name = artist
            text = artist
        case .album(let album, let artist, _):
            isAlbum = true
            name = Self.withoutEdition(album)
            text = [artist.flatMap(Self.credited), name].compactMap(\.self).joined(separator: " ")
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !isAlbum || knowsAlbums else { return nil }
        return switch self {
        case .rateYourMusic:
            Self.url("rateyourmusic.com", "/search", ["searchterm": text, "searchtype": isAlbum ? "l" : "a"])
        case .albumOfTheYear:
            Self.url("www.albumoftheyear.org", isAlbum ? "/search/albums/" : "/search/artists/", ["q": text])
        case .allMusic:
            Self.url("www.allmusic.com", "/search/\(isAlbum ? "albums" : "artists")/\(Self.escaped(text))")
        case .discogs:
            Self.url("www.discogs.com", "/search", ["q": text, "type": isAlbum ? "master" : "artist"])
        case .lastFM:
            Self.url("www.last.fm", isAlbum ? "/search/albums" : "/search/artists", ["q": text])
        case .listenBrainz:
            Self.url("listenbrainz.org", "/search/", ["search_term": text, "search_type": isAlbum ? "album" : "artist"])
        case .musicBrainz:
            Self.url("musicbrainz.org", "/search", ["query": text, "type": isAlbum ? "release_group" : "artist"])
        case .metalArchives:
            Self.url("www.metal-archives.com", "/search", ["searchString": name, "type": isAlbum ? "album_title" : "band_name"])
        case .genius:
            Self.url("genius.com", "/search", ["q": text])
        case .whoSampled:
            Self.url("www.whosampled.com", "/search/", ["q": text])
        case .wikipedia:
            Self.url("\(Self.wikipedia(for: locale)).wikipedia.org", "/w/index.php", ["search": text])
        case .setlistFM:
            Self.url("www.setlist.fm", "/search", ["query": text])
        case .songkick:
            Self.url("www.songkick.com", "/search", ["query": text, "type": "artists"])
        case .bandcamp:
            Self.url("bandcamp.com", "/search", ["q": text, "item_type": isAlbum ? "a" : "b"])
        case .qobuz:
            Self.url("www.qobuz.com", "/\(Self.qobuzShop(for: locale))/search/\(isAlbum ? "albums" : "artists")/\(Self.escaped(text))")
        case .appleMusic:
            Self.url("music.apple.com", "/search", ["term": text])
        case .spotify:
            Self.url("open.spotify.com", "/search/\(Self.escaped(text))/\(isAlbum ? "albums" : "artists")")
        case .tidal:
            Self.url("tidal.com", "/search", ["q": text])
        case .deezer:
            Self.url("www.deezer.com", "/search/\(Self.escaped(text))/\(isAlbum ? "album" : "artist")")
        case .youTubeMusic:
            Self.url("music.youtube.com", "/search", ["q": text])
        case .youTube:
            Self.url("www.youtube.com", "/results", ["search_query": text])
        case .soundCloud:
            Self.url("soundcloud.com", isAlbum ? "/search/albums" : "/search/people", ["q": text])
        }
    }

    /// Every language with a code of two letters has a Wikipedia.
    static func wikipedia(for locale: Locale) -> String {
        guard let code = locale.language.languageCode?.identifier.lowercased(), code.wholeMatch(of: #/[a-z]{2}/#) != nil else { return "en" }
        return code
    }

    /// Qobuz has a shop for each country, and no address that finds the right one.
    private static func qobuzShop(for locale: Locale) -> String {
        ["IT": "it-it", "FR": "fr-fr", "DE": "de-de", "ES": "es-es", "GB": "gb-en"][locale.region?.identifier ?? ""] ?? "us-en"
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

    private static func url(_ host: String, _ path: String, _ query: KeyValuePairs<String, String> = [:]) -> URL? {
        let items = query.map { "\($0.key)=\(escaped($0.value))" }.joined(separator: "&")
        return URL(string: "https://\(host)\(path)\(items.isEmpty ? "" : "?\(items)")")
    }
}
