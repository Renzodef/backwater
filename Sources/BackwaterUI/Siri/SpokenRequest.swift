import BackwaterGlance
import BackwaterKit
import Foundation

/// What someone asked a voice assistant to play.
public struct SpokenRequest: Equatable, Sendable {
    public enum Kind: Sendable {
        case any, artist, album, playlist, song, genre
    }

    public var kind: Kind = .any
    public var name: String?
    public var artist: String?
    public var album: String?
    public var genre: String?

    public init(kind: Kind = .any, name: String? = nil, artist: String? = nil, album: String? = nil, genre: String? = nil) {
        self.kind = kind
        self.name = name
        self.artist = artist
        self.album = album
        self.genre = genre
    }
}

/// Something that can be played, with a name that survives being handed to the system and back.
public enum SpokenMatch: Equatable, Sendable {
    case hit(SearchHit)
    case genre(String)
    /// No name was given: the music that was playing last, or the favorites.
    case anything

    public var title: String {
        switch self {
        case .hit(let hit): hit.name
        case .genre(let name): name
        case .anything: String(localized: "Your music")
        }
    }
}

extension AppModel {
    /// The app may have been opened for this request only. False when nobody is signed in.
    public func readyForRequest() async -> Bool {
        if phase == .launching { Task { await start() } }
        for _ in 0..<100 where phase == .launching { try? await Task.sleep(for: .milliseconds(50)) }
        // The names come from the last sync, which is read from the device.
        for _ in 0..<40 where phase == .ready && visibleArtists.isEmpty && !isOffline { try? await Task.sleep(for: .milliseconds(50)) }
        return phase == .ready
    }

    /// The names that are known without asking the server.
    var nameIndex: SearchIndex {
        SearchIndex(artists: visibleArtists, albums: visibleAlbums, playlists: [library.favorites] + library.playlists,
                    songs: isOffline ? downloads.index.allSongs : library.starred.songs)
    }

    public func find(_ request: SpokenRequest) async -> SpokenMatch? {
        let artist = request.artist?.trimmed, album = request.album?.trimmed, genre = request.genre?.trimmed
        guard let name = request.name?.trimmed ?? album ?? artist else {
            guard let genre else { return .anything }
            // Speech gives "jazz", and the library may only have "Jazz Fusion".
            return visibleAlbums.compactMap(\.genre).first { $0.localizedCaseInsensitiveCompare(genre) == .orderedSame }.map { .genre($0) }
                ?? visibleAlbums.compactMap(\.genre).first { $0.localizedStandardContains(genre) }.map { .genre($0) }
        }
        let kind: SpokenRequest.Kind = request.name?.trimmed != nil ? request.kind : album != nil ? .album : .artist
        let index = nameIndex
        for text in SearchQuery.candidates(for: name) {
            let extra = kind == .artist || kind == .playlist ? SearchResults() : await search([text, artist].compactMap { $0 }.joined(separator: " "))
            let hits = index.hits(for: text, extra: extra, trustsExtra: false).filter { $0.fits(kind) && (artist == nil || $0.isBy(artist!)) }
            if let hit = hits.first { return .hit(hit) }
        }
        // A name that was heard a little wrong is still better than no music.
        if let hit = index.closest(to: name, where: { $0.fits(kind) && (artist == nil || $0.isBy(artist!)) }) { return .hit(hit) }
        guard kind == .genre || kind == .any else { return kind == .song || kind == .album ? await find(SpokenRequest(name: name)) : nil }
        return visibleAlbums.compactMap(\.genre).first { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }.map { .genre($0) }
    }

    /// Plays it, or adds it to the queue. A mix of an artist or a genre is more like what people ask for than the first album.
    @discardableResult
    public func play(_ match: SpokenMatch, shuffled: Bool? = nil, place: QueuePlace? = nil) async -> Bool {
        var songs: [Song] = []
        var mixes = false
        var playlist: Playlist?
        switch match {
        case .anything:
            if place == nil, player.current != nil, shuffled != true {
                player.resume()
                return true
            }
            songs = playable(library.starred.songs)
            if songs.isEmpty, let album = visibleAlbums.max(by: { ($0.created ?? .distantPast) < ($1.created ?? .distantPast) }) { songs = await self.songs(of: album) }
            mixes = true
        case .genre(let name):
            songs = isOffline ? downloads.index.allSongs.filter { $0.genre == name } : await library.songs(ofGenre: name)
            mixes = true
        case .hit(.artist(let artist)):
            songs = await self.songs(of: artist)
            mixes = true
        case .hit(.album(let album)): songs = await self.songs(of: album)
        case .hit(.playlist(let found)):
            songs = await self.songs(of: found)
            playlist = found
        case .hit(.song(let song)): songs = playable([song])
        }
        guard !songs.isEmpty else { return false }
        if let place { return enqueue(songs, place, from: playlist) }
        player.play(songs, shuffled: shuffled ?? mixes, playlistID: playlist?.id)
        return true
    }

    /// A button outside the app. The widget shows the result as soon as this ends.
    public func perform(_ action: PlaybackAction) async {
        guard await readyForRequest() else { return }
        switch action {
        case .toggle where player.current == nil: await play(.anything)
        case .toggle:
            let wasPlaying = player.intendsToPlay
            player.togglePlayPause()
            // The engine says a moment later that it stopped, and the button must not show the old state.
            for _ in 0..<20 where player.intendsToPlay == wasPlaying { try? await Task.sleep(for: .milliseconds(25)) }
        case .next: player.next()
        case .previous: player.previous()
        }
        player.glance.write()
    }

    /// Artists that an assistant should learn to recognize, those of favorite songs first and then the ones with most albums.
    public var spokenArtists: [String] {
        let names = library.starred.songs.compactMap(\.artist) + visibleArtists.sorted { ($0.albumCount ?? 0) > ($1.albumCount ?? 0) }.map(\.name)
        var seen = Set<String>()
        return Array(names.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(500))
    }
}

private extension String {
    var trimmed: String? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

private extension SearchHit {
    func fits(_ kind: SpokenRequest.Kind) -> Bool {
        switch (kind, self) {
        case (.any, _), (.artist, .artist), (.album, .album), (.playlist, .playlist), (.song, .song): true
        default: false
        }
    }
}
