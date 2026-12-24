import BackwaterKit
import Foundation

extension AppModel {
    /// Favorites always come first.
    public var visiblePlaylists: [Playlist] {
        [library.favorites] + (isOffline
            ? downloads.index.pinnedPlaylists.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : library.playlists)
    }

    /// Everything the main screen needs to list one part of the library.
    func listingInput(kind: LibraryKind, filters: Set<LibraryFilter>) -> ListingInput {
        let isDownloaded = filters.contains(.downloaded)
        let isFavorite = filters.contains(.favorites)
        var facts = LibraryFacts()
        facts.hasPlayHistory = usesPlayHistory
        let lists = downloads.lists
        // The full sets are only needed by their filter. A chip only needs to know whether there is anything at all,
        // and then a heart or a download does not make the whole list again.
        let something: Set = ["something"]
        if isFavorite {
            facts.favoriteSongs = library.starredSongs
            facts.favoriteAlbums = library.starredAlbums
            facts.favoriteArtists = library.starredArtists
        } else if kind == .artists, !library.starredArtists.isEmpty {
            facts.favoriteArtists = something
        } else if kind == .albums, !library.starredAlbums.isEmpty {
            facts.favoriteAlbums = something
        }
        if isDownloaded {
            facts.downloadedSongs = lists.songIDs
            facts.downloadedAlbums = lists.albumIDs
            facts.downloadedArtists = lists.artistIDs
            facts.downloadedPlaylists = Set(downloads.index.pinnedPlaylists.keys)
            if preferences.downloadFavorites { facts.downloadedPlaylists.insert(Playlist.favoritesID) }
        } else if !isOffline, !lists.songs.isEmpty {
            facts.downloadedSongs = something
        }
        var input = ListingInput(kind: kind, filters: filters, facts: facts, library: visibleAlbums)
        switch kind {
        case .albums:
            input.albumSort = preferences.albumSort
            // Downloads stay listed even when the server no longer has the album.
            input.albums = input.library.joined(with: isDownloaded && !isOffline ? lists.albums : [])
                .joined(with: isFavorite && !isOffline ? library.starred.albums : [])
        case .artists:
            input.artistSort = preferences.artistSort
            // The server lists the artists of albums. One who only appears on songs can still have a heart.
            input.artists = visibleArtists.joined(with: isFavorite && !isOffline ? library.starred.artists : [])
        case .playlists:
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

extension AppModel {
    /// The songs of an album to mark with a star. Nothing is asked while the stars are turned off.
    func popularSongs(of songs: [Song], albumID: String) async -> Set<String> {
        guard preferences.popularSongs else { return [] }
        return await library.popularSongs(of: songs, albumID: albumID)
    }

    /// Keeps the listen counts of downloaded albums on the device, so their stars are there without a connection.
    /// Also finds the albums downloaded before the stars were turned on, or while ListenBrainz did not answer.
    func keepPopularSongs() async {
        guard !isKeepingPopularSongs, !isPreview else { return }
        isKeepingPopularSongs = true
        defer { isKeepingPopularSongs = false }
        for id in downloads.index.pinnedAlbums.keys.sorted() {
            guard preferences.popularSongs, phase == .ready, !isOffline else { return }
            guard await !library.hasKeptListens(albumID: id), let detail = try? await library.albumDetail(id: id) else { continue }
            // Without an answer the rest waits for the next sync.
            guard await library.keepListens(of: detail.songs, albumID: id) else { return }
        }
    }
}
