import Foundation

/// A site that says more about an artist or an album than a music server can. The app only makes the address.
/// Nothing is asked before someone opens it.
public enum MusicSite: String, CaseIterable, Sendable {
    case rateYourMusic
    case discogs
    case lastFM
    case musicBrainz
    case metalArchives
    case bandcamp
    case appleMusic
    case spotify

    /// Ratings, editions and habits: what a library of one's own does not know. The shops and the rest are a matter of taste.
    public static let suggested: Set<MusicSite> = [.rateYourMusic, .discogs, .lastFM]

    public var name: String {
        switch self {
        case .rateYourMusic: "Rate Your Music"
        case .discogs: "Discogs"
        case .lastFM: "Last.fm"
        case .musicBrainz: "MusicBrainz"
        case .metalArchives: "Metal Archives"
        case .bandcamp: "Bandcamp"
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        }
    }

    public enum Subject: Hashable, Sendable {
        case artist(String)
        case album(String, artist: String?)
    }

    /// The results of the site for this name. They have no identifiers in common with the server, so a search is the only
    /// way that always leads somewhere.
    public func address(of subject: Subject) -> URL? {
        let isAlbum: Bool
        let text: String
        // Metal Archives looks for one name at a time.
        let name: String
        switch subject {
        case .artist(let artist):
            isAlbum = false
            name = artist
            text = artist
        case .album(let album, let artist):
            isAlbum = true
            name = Self.withoutEdition(album)
            text = [artist.flatMap(Self.credited), name].compactMap(\.self).joined(separator: " ")
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return switch self {
        case .rateYourMusic:
            Self.url("rateyourmusic.com", "/search", ["searchterm": text, "searchtype": isAlbum ? "l" : "a"])
        case .discogs:
            Self.url("www.discogs.com", "/search", ["q": text, "type": isAlbum ? "master" : "artist"])
        case .lastFM:
            Self.url("www.last.fm", isAlbum ? "/search/albums" : "/search/artists", ["q": text])
        case .musicBrainz:
            Self.url("musicbrainz.org", "/search", ["query": text, "type": isAlbum ? "release_group" : "artist"])
        case .metalArchives:
            Self.url("www.metal-archives.com", "/search", ["searchString": name, "type": isAlbum ? "album_title" : "band_name"])
        case .bandcamp:
            Self.url("bandcamp.com", "/search", ["q": text, "item_type": isAlbum ? "a" : "b"])
        case .appleMusic:
            Self.url("music.apple.com", "/search", ["term": text])
        case .spotify:
            Self.url("open.spotify.com", "/search/\(Self.escaped(text))/\(isAlbum ? "albums" : "artists")")
        }
    }

    /// An album by many is filed under its own name.
    private static func credited(_ artist: String) -> String? {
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
