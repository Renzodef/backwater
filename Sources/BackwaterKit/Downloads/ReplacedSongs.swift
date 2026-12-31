import Foundation

extension Collection<Song> {
    /// The song of the album that took the place of one the server no longer has. A better file has another number there,
    /// and at times another spelling. The same recording counts most, then the same title, then the same place.
    public func successor(of song: Song) -> Song? {
        func place(_ song: Song) -> [Int?] { [song.discNumber ?? 1, song.track] }
        func title(_ song: Song) -> String { song.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        let recording = song.musicBrainzId.flatMap { $0.isEmpty ? nil : $0 }
        let ranked = compactMap { other -> (rank: Int, song: Song)? in
            let isThere = song.track != nil && place(other) == place(song)
            if let recording, other.musicBrainzId == recording { return (isThere ? 0 : 1, other) }
            if title(other) == title(song) { return (isThere ? 2 : 3, other) }
            return isThere ? (4, other) : nil
        }
        return ranked.min { $0.rank < $1.rank }?.song
    }
}
