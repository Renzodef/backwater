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

    /// The pins that still exist, with their current names and covers. Before the library has arrived, and for artists
    /// who only appear on songs, what the pin remembers is enough. Offline only what is on the device can be opened.
    var pinnedRoutes: [(pin: Pin, route: Route)] {
        preferences.home.pins.compactMap { pin in
            switch pin.kind {
            case .album:
                if let album = visibleAlbums.first(where: { $0.id == pin.itemID }) { return (Pin(album), .album(album)) }
                if !isOffline, library.albums.isEmpty { return (pin, .album(Album(id: pin.itemID, name: pin.name, coverArt: pin.coverArt))) }
            case .artist:
                if let artist = visibleArtists.first(where: { $0.id == pin.itemID }) { return (pinned(artist), .artist(artist)) }
                if !isOffline { return (pin, .artist(Artist(id: pin.itemID, name: pin.name, coverArt: pin.coverArt))) }
            case .playlist:
                if let playlist = visiblePlaylists.first(where: { $0.id == pin.itemID }) { return (Pin(playlist), .playlist(playlist)) }
                if !isOffline, !library.hasLoadedHome { return (pin, .playlist(Playlist(id: pin.itemID, name: pin.name, coverArt: pin.coverArt))) }
            }
            return nil
        }
    }

    private func pinned(_ artist: Artist) -> Pin {
        var pin = Pin(artist)
        pin.coverArt = library.cover(of: artist)
        return pin
    }

    func cover(of pin: Pin) -> String? {
        pin.kind == .artist ? library.cover(of: Artist(id: pin.itemID, name: pin.name, coverArt: pin.coverArt)) : pin.coverArt
    }

    /// The rows worth offering. Most of them would always be empty on a server that keeps no play history.
    var offeredRows: [HomeRow] { preferences.home.rows.map(\.row).filter { !$0.needsHistory || library.hasPlayHistory } }

    func albums(in row: HomeRow) -> [Album] {
        guard !row.needsHistory || library.hasPlayHistory else { return [] }
        let albums: [Album] = switch row {
        case .pinned: []
        case .recentlyPlayed: library.recentlyPlayed
        case .mostPlayed: library.mostPlayed
        case .rediscover: library.albums.rediscovered(facts: LibraryFacts())
        }
        guard isOffline else { return albums }
        return albums.filter { downloads.lists.albumIDs.contains($0.id) }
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
        case .playlists:
            if let playlist = listing.playlists.filter({ $0.songCount != 0 }).randomElement() { await play(playlist: playlist, shuffled: true) }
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
