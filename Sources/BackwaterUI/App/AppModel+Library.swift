import BackwaterKit
import Foundation
import SwiftUI

extension AppModel {
    /// Favorites always come first.
    public var visiblePlaylists: [Playlist] {
        [library.favorites] + (isOffline ? Array(downloads.index.pinnedPlaylists.values) : library.playlists).sorted(by: preferences.playlistSort)
    }

    /// Favorites have their place, so an order needs two other playlists.
    var canOrderPlaylists: Bool { (isOffline ? downloads.index.pinnedPlaylists.count : library.playlists.count) > 1 }

    /// Everything the main screen needs to list one part of the library.
    func listingInput(kind: LibraryKind, filters: Set<LibraryFilter>) -> ListingInput {
        let isDownloaded = filters.contains(.downloaded)
        var facts = LibraryFacts()
        facts.hasPlayHistory = usesPlayHistory
        let lists = downloads.lists
        // The full sets are only needed by their filter. A chip only needs to know whether there is anything at all,
        // and then a download does not make the whole list again.
        if isDownloaded {
            facts.downloadedSongs = lists.songIDs
            facts.downloadedAlbums = lists.albumIDs
            facts.downloadedArtists = lists.artistIDs
            facts.downloadedPlaylists = Set(downloads.index.pinnedPlaylists.keys)
            if preferences.downloadFavorites { facts.downloadedPlaylists.insert(Playlist.favoritesID) }
        } else if !isOffline, !lists.songs.isEmpty {
            facts.downloadedSongs = ["something"]
        }
        var input = ListingInput(kind: kind, filters: filters, facts: facts, library: visibleAlbums)
        switch kind {
        case .albums:
            input.albumSort = preferences.albumSort
            // Downloads stay listed even when the server no longer has the album.
            input.albums = input.library.joined(with: isDownloaded && !isOffline ? lists.albums : [])
        case .artists:
            input.artistSort = preferences.artistSort
            input.artists = visibleArtists
        case .playlists:
            input.playlistSort = preferences.playlistSort
            input.playlists = visiblePlaylists
        }
        return input
    }

    func finderInput(filters: Set<LibraryFilter>) -> Finder.Input {
        let base = listingInput(kind: .albums, filters: filters)
        // The server knows every song. These are the ones that can be found before it answers.
        return Finder.Input(filters: filters, facts: base.facts, artists: visibleArtists, albums: base.albums, playlists: visiblePlaylists,
                            songs: downloads.lists.songs + (isOffline ? [] : library.starred.songs))
    }

    /// Whether to show what depends on the play history: the server keeps one and the user wants to use it.
    var usesPlayHistory: Bool { library.hasPlayHistory && preferences.scrobble }

    /// The rows with something to show.
    var historyRows: [(row: HistoryRow, albums: [Album])] {
        HistoryRow.allCases.map { ($0, albums(in: $0)) }.filter { !$0.albums.isEmpty }
    }

    func albums(in row: HistoryRow) -> [Album] {
        guard usesPlayHistory else { return [] }
        let albums = switch row {
        case .recentlyPlayed: library.recentlyPlayed
        case .mostPlayed: library.mostPlayed
        case .rediscover: library.albums.rediscovered(facts: LibraryFacts())
        }
        return isOffline ? albums.filter { downloads.lists.albumIDs.contains($0.id) } : albums
    }
}

private extension Array where Element: Identifiable, Element.ID == String {
    /// Adds what is not in the list yet. Without anything to add it stays the very same array, which is quick to compare.
    func joined(with others: [Element]) -> [Element] {
        guard !others.isEmpty else { return self }
        let known = Set(map(\.id))
        let missing = others.filter { !known.contains($0.id) }
        return missing.isEmpty ? self : self + missing
    }
}

/// The songs of an album to mark with a star, or why there are none.
enum AlbumStars: Equatable {
    case songs(Set<String>)
    case missing(Obstacle)

    enum Obstacle {
        case unrecognized, tooFewPlays, offline, unanswered

        var message: LocalizedStringResource {
            switch self {
            case .unrecognized: "Stars not calculated: songs not recognized"
            case .tooFewPlays: "Stars not calculated: few plays on ListenBrainz"
            case .offline: "Stars not calculated: no connection"
            case .unanswered: "Stars not calculated: the service does not answer"
            }
        }
    }
}

extension AppModel {
    /// Heard at once, also in the car.
    public func setEqualizer(_ equalizer: Equalizer) {
        preferences.equalizer = equalizer
        player.applyEqualizer(equalizer)
    }

    /// Shows the words of one song earlier or later, also in the car.
    public func setLyricsOffset(_ seconds: Double, for song: Song) {
        preferences.setLyricsOffset(seconds, for: song)
        player.lyricsTimingChanged()
    }

    /// Nil while the stars are turned off. Then nothing is asked.
    func popularSongs(of songs: [Song], on album: Album, recalculating: Bool = false) async -> AlbumStars? {
        guard preferences.popularSongs else { return nil }
        return await library.popularSongs(of: songs, on: album, recalculating: recalculating)
    }

    /// Keeps the listen counts of downloaded albums on the device, so their stars are there without a connection.
    /// Also finds the albums downloaded before the stars were turned on, or while ListenBrainz did not answer.
    func keepPopularSongs() async {
        guard !isKeepingPopularSongs, !isPreview else { return }
        isKeepingPopularSongs = true
        defer { isKeepingPopularSongs = false }
        // Names are looked up at other addresses than recordings. The one that does not answer waits for the next sync.
        var silent: Set<Bool> = []
        let albums = Set(downloads.index.pinnedAlbums.keys).union(downloads.index.starSongs.keys)
        for id in albums.sorted() where silent.count < 2 {
            guard preferences.popularSongs, phase == .ready, !isOffline else { return }
            guard await !library.hasKeptListens(albumID: id), let detail = try? await library.albumDetail(id: id) else { continue }
            let isByName = PopularSongs.comparison(of: detail.songs, on: detail.album)?.isByName ?? false
            guard !silent.contains(isByName) else { continue }
            if await !library.keepListens(of: detail.songs, on: detail.album) { silent.insert(isByName) }
        }
    }
}
