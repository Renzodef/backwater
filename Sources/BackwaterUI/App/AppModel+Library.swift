import BackwaterKit
import Foundation

extension AppModel {
    /// Playing starts from here in a very long list, so the queue stays quick to save and to show.
    static let longestQueue = 500

    public var visibleSongs: [Song] { isOffline ? downloads.lists.songs : library.songs }

    public var visiblePlaylists: [Playlist] {
        isOffline ? downloads.index.pinnedPlaylists.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : library.playlists
    }

    /// Everything the main screen needs to list one part of the library.
    func listingInput(kind: LibraryKind, filters: Set<LibraryFilter>) -> ListingInput {
        let isDownloaded = filters.contains(.downloaded)
        let isFavorite = filters.contains(.favorites)
        var facts = LibraryFacts()
        let lists = downloads.lists
        // The full sets are only needed by their filter. A chip only needs to know whether there is anything at all,
        // and then a heart or a download does not make the whole list again.
        let something: Set = ["something"]
        if isFavorite {
            facts.favoriteSongs = library.starredSongs
            facts.favoriteAlbums = library.starredAlbums
            facts.favoriteArtists = library.starredArtists
        } else if !(library.starredSongs.isEmpty && library.starredAlbums.isEmpty && library.starredArtists.isEmpty) {
            facts.favoriteSongs = something
        }
        if isDownloaded {
            facts.downloadedSongs = lists.songIDs
            facts.downloadedAlbums = lists.albumIDs
            facts.downloadedArtists = lists.artistIDs
            facts.downloadedPlaylists = Set(downloads.index.pinnedPlaylists.keys)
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
        case .songs:
            input.songSort = preferences.songSort
            // These two lists are complete at once, without reading every song.
            input.songs = isDownloaded ? lists.songs : isFavorite && !isOffline ? library.starred.songs : visibleSongs
        case .playlists:
            input.playlists = visiblePlaylists
        }
        return input
    }

    func finderInput(filters: Set<LibraryFilter>) -> Finder.Input {
        let base = listingInput(kind: .albums, filters: filters)
        return Finder.Input(filters: filters, facts: base.facts, artists: visibleArtists, albums: base.albums, playlists: visiblePlaylists,
                            songs: filters.contains(.downloaded) || library.songs.isEmpty ? downloads.lists.songs + (isOffline ? [] : library.starred.songs) : visibleSongs)
    }

    /// The pins that still exist, with their current names and covers. Before the library has arrived, and for artists
    /// who only appear on songs, what the pin remembers is enough. Offline only what is on the device can be opened.
    var pinnedRoutes: [(pin: Pin, route: Route)] {
        preferences.home.pins.compactMap { pin in
            switch pin.kind {
            case .album:
                if let album = visibleAlbums.first(where: { $0.id == pin.itemID }) { return (Pin(album), .album(album)) }
                if !isOffline, library.albums.isEmpty { return (pin, .album(Album(id: pin.itemID, name: pin.name, coverArt: pin.coverArt))) }
            case .artist:
                if let artist = visibleArtists.first(where: { $0.id == pin.itemID }) { return (Pin(artist), .artist(artist)) }
                if !isOffline { return (pin, .artist(Artist(id: pin.itemID, name: pin.name, coverArt: pin.coverArt))) }
            case .playlist:
                if let playlist = visiblePlaylists.first(where: { $0.id == pin.itemID }) { return (Pin(playlist), .playlist(playlist)) }
                if !isOffline, !library.hasLoadedHome { return (pin, .playlist(Playlist(id: pin.itemID, name: pin.name, coverArt: pin.coverArt))) }
            }
            return nil
        }
    }

    func albums(in row: HomeRow) -> [Album] {
        let albums: [Album] = switch row {
        case .pinned: []
        case .recentlyPlayed: library.recentlyPlayed
        case .mostPlayed: library.mostPlayed
        case .rediscover: library.albums.rediscovered(facts: LibraryFacts())
        }
        guard isOffline else { return albums }
        return albums.filter { downloads.lists.albumIDs.contains($0.id) }
    }

    /// Plays a long list from one of its songs. Only the neighborhood goes into the queue.
    func play(from song: Song, in songs: [Song]) {
        guard songs.count > Self.longestQueue, let position = songs.firstIndex(where: { $0.id == song.id }) else {
            play(songs: songs, startAt: song)
            return
        }
        let start = max(0, position - 50)
        play(songs: Array(songs[start..<min(songs.count, start + Self.longestQueue)]), startAt: song)
    }

    /// One tap for those who do not want to choose. It picks from what is on the screen.
    func surprise(from listing: Listing) async {
        switch listing.kind {
        case .albums:
            let playing = player.currentSong?.albumId
            let others = listing.albums.filter { $0.id != playing }
            if let album = (others.isEmpty ? listing.albums : others).randomElement() { await play(album: album) }
        case .artists:
            if let artist = listing.artists.randomElement() { await play(artist: artist, shuffled: true) }
        case .songs:
            play(songs: Array(playable(listing.songs).shuffled().prefix(Self.longestQueue)))
        case .playlists:
            if let playlist = listing.playlists.randomElement() { await play(playlist: playlist, shuffled: true) }
        }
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
