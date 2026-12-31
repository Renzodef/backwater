import BackwaterKit
import Foundation

/// Where songs go when something else is playing.
public enum QueuePlace: CaseIterable, Hashable, Sendable {
    case next
    /// After everything else in the queue.
    case last

    var title: String {
        switch self {
        case .next: String(localized: "Play next")
        case .last: String(localized: "Play last")
        }
    }

    /// For the narrow buttons in the car.
    var shortTitle: String {
        switch self {
        case .next: String(localized: LocalizedStringResource("queue.next", defaultValue: "Next"))
        case .last: String(localized: LocalizedStringResource("queue.last", defaultValue: "Last"))
        }
    }

    var symbol: String {
        switch self {
        case .next: "text.line.first.and.arrowtriangle.forward"
        case .last: "text.line.last.and.arrowtriangle.forward"
        }
    }

    /// For songs that are in the queue already.
    var moveTitle: String {
        switch self {
        case .next: String(localized: "To the top")
        case .last: String(localized: "To the end")
        }
    }

    var moveSymbol: String {
        switch self {
        case .next: "arrow.up.to.line"
        case .last: "arrow.down.to.line"
        }
    }
}

extension AppModel {
    public func songs(of album: Album) async -> [Song] {
        let songs = isOffline ? [] : await library.songs(forAlbum: album)
        return songs.isEmpty ? downloads.index.songs(inAlbum: album.id) : songs
    }

    public func songs(of artist: Artist) async -> [Song] {
        guard isOffline else { return await library.songs(forArtist: artist) }
        let songs = downloads.lists.albums.filter { $0.isBy(artist) }.sorted(by: SortChoice(key: .year, ascending: true))
            .flatMap { downloads.index.songs(inAlbum: $0.id) }
        // Someone may also be a guest on the albums of others.
        let known = Set(songs.map(\.id))
        return songs + downloads.lists.songs.filter { $0.artistId == artist.id && !known.contains($0.id) }
    }

    public func songs(of playlist: Playlist) async -> [Song] {
        playable(sorted((try? await library.playlistDetail(id: playlist.id))?.songs ?? [], in: playlist))
    }

    /// The playlist that the current song was started from, with the name it has now. Nil once it is deleted.
    var playingPlaylist: Playlist? {
        guard let id = player.current?.playlistID else { return nil }
        if id == Playlist.favoritesID { return library.favorites }
        return library.playlists.first { $0.id == id } ?? downloads.index.pinnedPlaylists[id]
    }

    // MARK: Similar music

    /// What follows at the end of the queue or in a radio. Nil when the server did not answer.
    func music(after song: Song) async -> [Song]? {
        let queue = player.queue
        let queued = queue.items.map(\.song)
        guard !isOffline, let client = library.client else { return SimilarMusic.onDevice(downloads.index.allSongs, like: song, besides: queued) }
        // A radio stays with what it was started from for as long as there is something new.
        return try? await client.musicLike(([queue.radioID, song.id].compactMap { $0 }), after: song, besides: queued)
    }

    public func startRadio(from song: Song) {
        guard isPlayable(song) else { return library.notice = String(localized: "Nothing to play here") }
        let goesOn = player.currentSong?.id == song.id && player.intendsToPlay
        player.startRadio(with: song, like: song.id)
        // The music does not change, so nothing else would show that the radio has begun.
        if goesOn { library.notice = String(localized: "Similar music follows") }
    }

    public func startRadio(from album: Album) async {
        startRadio(with: await songs(of: album), like: album.id)
    }

    /// Any song of the artist to begin with. One album is enough for that, and comes sooner than all of them.
    public func startRadio(from artist: Artist) async {
        let albums = isOffline ? [] : (try? await library.artistDetail(id: artist.id))?.albums ?? []
        if let album = albums.randomElement() {
            startRadio(with: await songs(of: album).filter { $0.artistId == artist.id || $0.artistId == nil }, like: artist.id)
        } else {
            startRadio(with: await songs(of: artist), like: artist.id)
        }
    }

    private func startRadio(with songs: [Song], like id: String) {
        guard let song = playable(songs).randomElement() else { return library.notice = String(localized: "Nothing to play here") }
        player.startRadio(with: song, like: id)
    }

    /// Adds songs to the queue and says so. Without anything playing they start at once. Returns whether there was anything to add.
    @discardableResult
    public func enqueue(_ songs: [Song], _ place: QueuePlace, from playlist: Playlist? = nil) -> Bool {
        let songs = playable(songs)
        guard !songs.isEmpty else {
            library.notice = String(localized: "Nothing to play here")
            return false
        }
        let startsNow = player.queue.isEmpty
        switch place {
        case .next: player.playNext(songs, playlistID: playlist?.id)
        case .last: player.playLast(songs, playlistID: playlist?.id)
        }
        guard !startsNow else { return true }
        library.notice = switch place {
        case .next: String(localized: "Plays after this song")
        case .last: String(localized: "Added at the end of the queue")
        }
        return true
    }
}
