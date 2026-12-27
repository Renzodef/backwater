import Foundation

/// Chooses what follows when the queue ends.
public enum SimilarMusic {
    /// How many songs join the queue at a time.
    public static let count = 25
    /// With fewer than this, songs of the same genre are asked for too.
    static let enough = 10

    /// The songs that the queue does not have, each once. Another edition of the same song counts as the same.
    public static func new(in songs: [Song], besides queue: [Song], count: Int = count) -> [Song] {
        var known = Set(queue.flatMap(names))
        var result: [Song] = []
        for song in songs where result.count < count {
            let names = names(song)
            guard known.isDisjoint(with: names) else { continue }
            known.formUnion(names)
            result.append(song)
        }
        return result
    }

    private static func names(_ song: Song) -> [String] {
        ["id:" + song.id, "name:" + "\(song.title)\n\(song.artistId ?? song.artist ?? "")".lowercased()]
    }

    /// Without the server: what is on the device and has the genre of the song.
    public static func onDevice(_ songs: [Song], like song: Song, besides queue: [Song]) -> [Song] {
        guard let genre = song.genre, !genre.isEmpty else { return [] }
        return new(in: songs.filter { $0.genre == genre }.shuffled(), besides: queue)
    }
}

extension SubsonicClient {
    /// Songs like something, which can be a song, an album or an artist. The server knows them from its own sources, like Last.fm or Deezer.
    public func similarSongs(to id: String, count: Int = 50) async throws -> [Song] {
        try await body("getSimilarSongs", [URLQueryItem(name: "id", value: id), URLQueryItem(name: "count", value: String(count))],
                       as: SimilarSongsBody.self).similarSongs?.song ?? []
    }

    /// What goes on after a song: like the first of `ids` that leads anywhere, and with the genre of the song when that is not enough.
    /// Throws only when the server does not answer.
    public func musicLike(_ ids: [String], after song: Song, besides queue: [Song]) async throws -> [Song] {
        var found: [Song] = []
        func add(_ load: () async throws -> [Song]) async throws {
            guard found.count < SimilarMusic.enough else { return }
            do {
                found += SimilarMusic.new(in: try await load(), besides: queue + found, count: SimilarMusic.count - found.count)
            } catch SubsonicError.unreachable(let reason) {
                throw SubsonicError.unreachable(reason)
            } catch {
                // This server has no such answer, so the next one is tried.
                try Task.checkCancellation()
            }
        }
        for id in ids { try await add { try await similarSongs(to: id) } }
        if let genre = song.genre, !genre.isEmpty { try await add { try await randomSongs(count: 50, genre: genre) } }
        return found
    }
}
