import Foundation

/// A song that has no identifier, with the names it has in the library.
public struct SongName: Hashable, Sendable {
    public var title: String
    public var artist: String

    public init(title: String, artist: String) {
        self.title = title
        self.artist = artist
    }
}

/// Files, shops and MusicBrainz rarely agree on case, accents, guests and remarks in brackets.
/// This finds the other ways to write a name, and tells whether two names mean the same song.
enum SongNames {
    struct Spelling: Hashable {
        var artist: String
        var title: String
    }

    /// What a search found.
    struct Candidate: Decodable {
        var recording_mbid: String
        var recording_name: String
        var artist_credit_name: String
        var release_name: String?
    }

    static func words(_ name: String) -> Set<String> {
        let plain = LibrarySort.fold(name).filter { !"'’‘`´".contains($0) }
        return Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    /// How many words two names share, from 0 to 1.
    static func likeness(_ one: String, _ other: String) -> Double {
        let (one, other) = (words(one), words(other))
        guard !one.isEmpty, !other.isEmpty else { return 0 }
        return Double(2 * one.intersection(other).count) / Double(one.count + other.count)
    }

    /// "Low Tide (feat. Ines Morrow)" is "Low Tide" with "Ines Morrow".
    static func withoutGuest(_ title: String) -> (title: String, guest: String?) {
        let inBrackets = #/\s*[\(\[]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^\)\]]*)[\)\]]/#.ignoresCase()
        let atTheEnd = #/\s+(?:feat\.?|ft\.?|featuring)\s+(.*)$/#.ignoresCase()
        let guest = (title.firstMatch(of: inBrackets) ?? title.firstMatch(of: atTheEnd)).map { String($0.output.1) }
        return (title.replacing(inBrackets, with: "").replacing(atTheEnd, with: "").trimmingCharacters(in: .whitespaces), guest)
    }

    /// "Low Tide (Album Version (Explicit))" is "Low Tide". A title that is all in brackets stays.
    static func withoutRemarks(_ title: String) -> String {
        var result = title
        while true {
            let shorter = result.replacing(#/\s*[\(\[][^\(\)\[\]]*[\)\]]/#, with: "").trimmingCharacters(in: .whitespaces)
            guard !shorter.isEmpty, shorter != result else { return result }
            result = shorter
        }
    }

    /// The ways this song may be written on MusicBrainz, the one from the library first.
    static func spellings(of song: SongName, albumArtist: String) -> [Spelling] {
        let (title, guest) = withoutGuest(song.title)
        var artists = [albumArtist, song.artist]
        // Navidrome joins several artists with a comma, MusicBrainz names the guests after "feat.".
        if let comma = song.artist.range(of: ", ") {
            artists.append(song.artist.replacingCharacters(in: comma, with: " feat. "))
            artists.append(String(song.artist[..<comma.lowerBound]))
        }
        var result = artists.flatMap { [Spelling(artist: $0, title: song.title), Spelling(artist: $0, title: title)] }
        if let guest {
            result.append(Spelling(artist: "\(albumArtist) feat. \(guest.replacing(#/\s+and\s+/#.ignoresCase(), with: " & "))", title: title))
        }
        result.append(Spelling(artist: albumArtist, title: withoutRemarks(title)))
        var seen: Set<Spelling> = []
        return result.filter { !$0.title.isEmpty && seen.insert($0).inserted }
    }

    /// ListenBrainz gives up on longer questions.
    private static let longestSearch = 9

    /// What to search for. The album helps when a song has many versions, but makes the question a slow one.
    static func searches(for song: SongName, albumArtist: String, album: String) -> [String] {
        let title = withoutRemarks(withoutGuest(song.title).title)
        guard !words(title).isEmpty else { return [] }
        let short = "\(albumArtist) \(title)"
        let long = "\(short) \(album)"
        return long.split(separator: " ").count <= longestSearch ? [short, long] : [short]
    }

    /// A search also brings covers, concerts and songs with a similar name. Only the same artist, title and album count.
    static func best(of candidates: [Candidate], for song: SongName, albumArtist: String, album: String) -> Candidate? {
        let artists = [albumArtist, song.artist].map(words).filter { !$0.isEmpty }
        let title = withoutGuest(song.title).title
        let scored = candidates.compactMap { candidate -> (candidate: Candidate, score: Double)? in
            let credit = words(candidate.artist_credit_name)
            guard artists.contains(where: { $0.isSubset(of: credit) }) else { return nil }
            let sameAlbum = likeness(candidate.release_name ?? "", album)
            let other = withoutGuest(candidate.recording_name).title
            let sameTitle = max(likeness(other, title), likeness(withoutRemarks(other), withoutRemarks(title)))
            guard sameAlbum > 0.6, sameTitle > 0.5 else { return nil }
            return (candidate, sameAlbum + sameTitle)
        }
        return scored.max { $0.score < $1.score }?.candidate
    }

    /// The song on this album, with the same song on other albums: ListenBrainz may count its plays under any of them.
    static func recordings(in candidates: [Candidate], of song: SongName, albumArtist: String, album: String) -> Set<String> {
        guard let best = best(of: candidates, for: song, albumArtist: albumArtist, album: album) else { return [] }
        let others = candidates.filter {
            words($0.recording_name) == words(song.title) && words($0.artist_credit_name) == words(best.artist_credit_name)
        }
        return Set((others + [best]).map { $0.recording_mbid.lowercased() })
    }
}
