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
        isOffline ? downloads.index.allSongs.filter { $0.artistId == artist.id } : await library.songs(forArtist: artist)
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
