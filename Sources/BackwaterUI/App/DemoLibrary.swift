import Foundation
import BackwaterKit

enum DemoLibrary {
    private static let catalogue: [(artist: String, albums: [(title: String, year: Int, tracks: [String])])] = [
        ("Marea Bassa", [
            ("Il sale sulle mani", 2024, ["Porto vecchio", "Il sale sulle mani", "Lanterne", "Vento di terra", "Settembre lento", "Scogli", "Ultima barca", "Dopo la pioggia"]),
            ("Faro spento", 2021, ["Faro spento", "Maestrale", "Carta nautica", "Notturno", "Risalire"]),
        ]),
        ("Halden Row", [
            ("Paper Rivers", 2023, ["Low Tide Letters", "Paper Rivers", "Glasshouse", "North Platform", "Small Hours", "Kiln", "Winter Garden"]),
            ("A Quiet Engine", 2019, ["Ignition", "A Quiet Engine", "Halfway Lights", "Copper", "Slow Return", "Field Notes"]),
        ]),
        ("Oriel Vance", [
            ("Second Light", 2025, ["Second Light", "Amber Room", "Counterweight", "Linen", "Far Shore", "Evening Class", "Undertow", "Stay Awhile", "Closing Bell"]),
        ]),
        ("Kōri Ensemble", [
            ("Slow Weather", 2022, ["Thaw", "Slow Weather", "Paper Lantern", "Ridge Line", "Still Water"]),
            ("Night Ferry", 2018, ["Departure", "Night Ferry", "Harbour Lights", "Open Sea", "Arrival", "Dawn Dock"]),
        ]),
        ("The Lowland Choir", [
            ("Hymns for Empty Rooms", 2020, ["Vestibule", "Hymn I", "Stairwell", "Hymn II", "Attic Window", "Hymn III", "Leaving"]),
        ]),
        ("Sabbia Nera", [
            ("Cenere e miele", 2023, ["Cenere", "Miele", "La strada bianca", "Ferragosto", "Vulcano", "Casa di tufo", "Ritorno"]),
        ]),
        ("Mira Solen", [
            ("Tessellate", 2024, ["Mosaic", "Tessellate", "Blue Hour", "Parallel", "Soft Machine", "Afterimage", "Orbit", "Signal"]),
            ("Rooms", 2017, ["Hallway", "Kitchen Radio", "Bedroom Window", "Cellar Door"]),
        ]),
        ("Brask", [
            ("Iron Meadow", 2021, ["Furrow", "Iron Meadow", "Black Barn", "Harrow", "Stone Wall", "Frost"]),
        ]),
        ("Quartetto Levante", [
            ("Alba chiara", 2016, ["Preludio", "Alba chiara", "Mercato", "Siesta", "Passeggiata", "Notte"]),
        ]),
        ("Juno Hale", [
            ("Field Recordings", 2022, ["Rain on Tin", "Field Recordings", "Bus Depot", "Wren", "Long Grass", "Powerlines", "Home"]),
        ]),
    ]

    private static let reference = Date(timeIntervalSince1970: 1_797_000_000)

    static let artists: [Artist] = catalogue.enumerated().map { index, entry in
        Artist(id: "artist-\(index)", name: entry.artist, albumCount: entry.albums.count, coverArt: "demo:artist-\(index)")
    }

    static let albums: [Album] = {
        var result: [Album] = []
        for (artistIndex, entry) in catalogue.enumerated() {
            for (albumIndex, album) in entry.albums.enumerated() {
                let number = result.count
                result.append(Album(
                    id: "album-\(artistIndex)-\(albumIndex)", name: album.title, artist: entry.artist, artistId: "artist-\(artistIndex)",
                    coverArt: "demo:album-\(artistIndex)-\(albumIndex)", songCount: album.tracks.count,
                    duration: album.tracks.enumerated().reduce(0) { $0 + duration(number, $1.offset) },
                    playCount: (number * 37) % 23, created: reference.addingTimeInterval(-Double((number * 7) % 15) * 86_400 * 3),
                    played: reference.addingTimeInterval(-Double((number * 5) % 11) * 86_400), year: album.year
                ))
            }
        }
        return result.sorted(by: SortChoice(key: .dateAdded, ascending: false))
    }()

    private static func duration(_ album: Int, _ track: Int) -> Int {
        168 + ((album * 53 + track * 97) % 190)
    }

    static func songs(for album: Album) -> [Song] {
        let parts = album.id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return [] }
        let source = catalogue[parts[0]].albums[parts[1]]
        return source.tracks.enumerated().map { index, title in
            Song(id: "\(album.id)-\(index)", title: title, album: album.name, albumId: album.id, artist: album.artist,
                 artistId: album.artistId, track: index + 1, discNumber: 1, year: album.year, coverArt: album.coverArt,
                 duration: duration(parts[0] * 3 + parts[1], index), bitRate: 1411, suffix: "flac",
                 musicBrainzId: String(format: "00000000-0000-4000-8000-%04d%04d%04d", parts[0], parts[1], index))
        }
    }

    /// Invented records that make the library as large as a real one.
    static let archive: [Album] = {
        let first = ["Quiet", "Northern", "Paper", "Amber", "Hollow", "Second", "Silver", "Lento", "Bianco", "Distant", "Velvet", "Sotto", "Early", "Winter"]
        let second = ["Harbour", "Rooms", "Machines", "Giardino", "Signals", "Letters", "Orchard", "Mare", "Engines", "Lanterns", "Weather", "Tides", "Corridors"]
        let genres = ["Ambient", "Folk", "Jazz", "Doom Metal", "Post-Rock"]
        return (0..<168).map { index in
            let artist = artists[(index * 7) % artists.count]
            return Album(id: "archive-\(index)", name: "\(first[index % first.count]) \(second[(index * 5) % second.count])", artist: artist.name, artistId: artist.id,
                         coverArt: "demo:archive-\(index)", songCount: 9, playCount: index % 4 == 0 ? 0 : index % 17,
                         created: reference.addingTimeInterval(-Double(46 + index * 5) * 86_400),
                         played: index % 4 == 0 ? nil : reference.addingTimeInterval(-Double(20 + (index * 13) % 400) * 86_400),
                         year: 1988 + (index * 11) % 37, genre: genres[index % genres.count])
        }
    }()

    static let playlists: [Playlist] = [
        Playlist(id: "playlist-0", name: "Strada di notte", songCount: 18, duration: 4380, coverArt: "demo:playlist-0"),
        Playlist(id: "playlist-1", name: "Slow mornings", songCount: 24, duration: 5640, coverArt: "demo:playlist-1"),
        Playlist(id: "playlist-2", name: "Per lavorare", songCount: 41, duration: 9900, coverArt: "demo:playlist-2"),
    ]

    static let lyrics = Lyrics(lines: [
        "The harbour keeps its breath tonight",
        "Ropes asleep along the pier",
        "",
        "I count the lamps from left to right",
        "And every one of them is near",
        "",
        "Salt on my hands, salt on the stairs",
        "A door left open to the tide",
        "Whatever comes, it finds us there",
        "With nothing left we need to hide",
        "",
        "So let the water take the sound",
        "And bring it back a little slow",
        "The things we lost are still around",
        "They only moved where rivers go",
    ].enumerated().map { LyricLine(id: $0.offset, start: 18 + Double($0.offset) * 4.4, text: $0.element) }, isSynced: true, language: "eng")

    /// The same words with a time for each.
    static let timedLyrics: Lyrics = {
        var timed = lyrics
        for (index, line) in timed.lines.enumerated() {
            guard let start = line.start, !line.text.isEmpty else { continue }
            var place = 0
            let parts = line.text.split(separator: " ")
            timed.lines[index].words = parts.enumerated().map { number, word in
                defer { place += word.count + 1 }
                let step = 3.6 / Double(parts.count)
                return LyricWord(start: start + Double(number) * step, end: start + Double(number + 1) * step, range: place..<(place + word.count))
            }
        }
        return timed
    }()

    @MainActor
    static func install(in library: LibraryStore, hasStars: Bool = true) {
        library.artists = artists.sorted(by: SortChoice(key: .name, ascending: true))
        library.albums = albums
        library.recentlyAdded = Array(albums.prefix(10))
        library.recentlyPlayed = Array(albums.sorted(by: SortChoice(key: .lastPlayed, ascending: false)).prefix(8))
        library.mostPlayed = Array(albums.sorted(by: SortChoice(key: .playCount, ascending: false)).prefix(8))
        library.playlists = playlists
        for album in albums {
            let songs = songs(for: album)
            library.seed("album.\(album.id)", AlbumDetail(album: album, songs: songs))
            // The song that names the album is the one people know.
            if hasStars { library.seed("listens.\(album.id)", ListenCounts(listens: Dictionary(uniqueKeysWithValues: songs.compactMap { song in
                PopularSongs.recording(of: song).map { ($0, song.title == album.name ? 9000 : 2000) }
            }))) }
        }
        for artist in artists {
            library.seed("artist.\(artist.id)", ArtistDetail(artist: artist, albums: albums.filter { $0.artistId == artist.id }))
            library.seed("artistInfo.\(artist.id)", ArtistInfo(biography: "A small band from a harbour town, writing slow songs about tides, rooms and the long way home. Three records in, they still rehearse in the same boathouse where they started.", similarArtists: Array(artists.filter { $0.id != artist.id }.prefix(4))))
        }
        for (index, playlist) in playlists.enumerated() {
            let picked = albums.enumerated().filter { ($0.offset + index) % 3 == 0 }.flatMap { songs(for: $0.element).prefix(3) }
            library.seed("playlist.\(playlist.id)", PlaylistDetail(playlist: playlist, songs: Array(picked)))
        }
        let favourites = songs(for: albums[0]).prefix(3) + songs(for: albums[3]).prefix(2)
        library.setStarred(Starred(songs: Array(favourites)))
    }
}

/// Previews never ask anyone anything.
struct NoConnection: HTTPTransport {
    var isSlow = false

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if isSlow { try await Task.sleep(for: .seconds(60)) }
        throw URLError(.notConnectedToInternet)
    }
}

/// How far the stars of an album are in a preview.
public enum PreviewStars: Sendable {
    case ready
    case looking
    case unavailable
}
