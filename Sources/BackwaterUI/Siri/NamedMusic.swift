import BackwaterKit
import Foundation

/// Music as Siri and Shortcuts know it: a reference that stays the same, and what a person reads.
public struct NamedMusic: Equatable, Sendable {
    public var reference: MusicReference
    public var name: String
    public var detail: String

    init(_ hit: SearchHit) {
        name = hit.name
        switch hit {
        case .artist(let artist):
            reference = .artist(artist.id)
            detail = String(localized: "Artist")
        case .album(let album):
            reference = .album(album.id)
            detail = [String(localized: "Album"), album.artist].compactMap { $0 }.joined(separator: " · ")
        case .playlist(let playlist):
            reference = playlist.isFavorites ? .favorites : .playlist(playlist.id)
            detail = String(localized: "Playlist")
        case .song(let song):
            reference = .song(song.id)
            detail = [String(localized: "Song"), song.artist].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

public enum MusicActionError: LocalizedError, CustomLocalizedStringResourceConvertible {
    case signedOut
    case nothingThere
    case refused(String)

    public var errorDescription: String? {
        switch self {
        case .signedOut: String(localized: "Open Backwater and sign in first.")
        case .nothingThere: String(localized: "Nothing to play here")
        case .refused(let reason): reason
        }
    }

    /// Siri and Shortcuts read this one.
    public var localizedStringResource: LocalizedStringResource { "\(errorDescription ?? "")" }
}

/// What Siri and Shortcuts can do. The app may have been started in the background only for this.
extension AppModel {
    public func music(matching text: String) async -> [NamedMusic] {
        guard await readyForRequest() else { return [] }
        let index = nameIndex
        for query in SearchQuery.candidates(for: text) {
            let hits = index.hits(for: query, extra: await search(query))
            if !hits.isEmpty { return hits.prefix(20).map(NamedMusic.init) }
        }
        return index.closest(to: text).map { [NamedMusic($0)] } ?? []
    }

    public func music(_ references: [MusicReference]) async -> [NamedMusic] {
        guard await readyForRequest() else { return [] }
        var found: [NamedMusic] = []
        for reference in references {
            if let hit = await hit(for: reference) { found.append(NamedMusic(hit)) }
        }
        return found
    }

    /// Offered before anything is typed.
    public func suggestedMusic() async -> [NamedMusic] {
        guard await readyForRequest() else { return [] }
        return ([library.favorites] + library.playlists.sorted(by: preferences.playlistSort)).prefix(12).map { NamedMusic(.playlist($0)) }
            + library.recentlyAdded.prefix(12).map { NamedMusic(.album($0)) }
    }

    /// Playlists by name, or all of them.
    public func playlists(matching text: String? = nil) async -> [NamedMusic] {
        guard await readyForRequest() else { return [] }
        let all = [library.favorites] + library.playlists.sorted(by: preferences.playlistSort)
        guard let text else { return all.map { NamedMusic(.playlist($0)) } }
        return SearchIndex(playlists: all).hits(for: text).map(NamedMusic.init)
    }

    private func hit(for reference: MusicReference) async -> SearchHit? {
        switch reference {
        case .favorites: .playlist(library.favorites)
        case .playlist(let id): library.playlists.first { $0.id == id }.map { .playlist($0) }
        case .album(let id): visibleAlbums.first { $0.id == id }.map { .album($0) }
        case .artist(let id): visibleArtists.first { $0.id == id }.map { .artist($0) }
        case .song(let id): ((try? await song(id: id)) ?? downloads.index.songs[id]?.song).map { .song($0) }
        }
    }

    private func known(_ reference: MusicReference) async throws -> SearchHit {
        guard await readyForRequest() else { throw MusicActionError.signedOut }
        guard let hit = await hit(for: reference) else { throw MusicActionError.nothingThere }
        return hit
    }

    public func play(_ reference: MusicReference, shuffled: Bool, place: QueuePlace?) async throws {
        guard await play(.hit(try await known(reference)), shuffled: shuffled, place: place) else { throw MusicActionError.nothingThere }
    }

    public func startDownload(_ reference: MusicReference) async throws {
        _ = try await known(reference)
        guard !isOffline else { throw MusicActionError.refused(String(localized: "The music server cannot be reached.")) }
        if let shortage = downloads.shortage(for: try await songs(of: reference).songs) {
            throw MusicActionError.refused(String(localized: "Not enough space") + ". " + shortage.text)
        }
        try await download(reference)
    }

    public func createPlaylist(named name: String, with music: [MusicReference]) async throws {
        guard await readyForRequest() else { throw MusicActionError.signedOut }
        let songs = try await songs(of: music)
        guard await library.createPlaylist(name: name, songs: songs) else { throw refusal() }
    }

    public func add(_ music: [MusicReference], to reference: MusicReference) async throws {
        guard case .playlist(let playlist) = try await known(reference) else { throw MusicActionError.nothingThere }
        let songs = try await songs(of: music)
        guard !songs.isEmpty else { throw MusicActionError.nothingThere }
        guard await library.add(songs, to: playlist) else { throw refusal() }
    }

    private func songs(of music: [MusicReference]) async throws -> [Song] {
        var songs: [Song] = []
        for reference in music { songs += try await self.songs(of: reference).songs }
        return songs
    }

    /// The reason goes to whoever asked, not to a screen that may not be there.
    private func refusal() -> MusicActionError {
        defer { library.notice = nil }
        return .refused(library.notice ?? String(localized: "The music server cannot be reached."))
    }
}
