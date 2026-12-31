import Foundation

/// How many songs of an album, an artist or a playlist are on the device, and how many of them stay when the rest is removed.
public struct DownloadCount: Equatable, Sendable {
    /// Which songs those are.
    public enum Part: CaseIterable, Sendable {
        /// Nothing is left to download.
        case everything
        /// Only the songs with a star, as the user chose.
        case stars
        /// Nothing but favorites.
        case favorites
        /// Any others.
        case some
    }

    public var songs = 0
    public var staying = 0
    public var part = Part.some

    public var isComplete: Bool { part == .everything }
    public var removable: Int { songs - staying }

    public init() {}

    /// Pass songs that are on the device. One that appears twice counts once.
    public init(_ downloaded: some Sequence<String>, staying: Set<String>, part: Part = .some) {
        let ids = Set(downloaded)
        songs = ids.count
        self.staying = staying.isEmpty ? 0 : ids.count(where: staying.contains)
        self.part = songs > 0 ? part : .some
    }

    /// For the songs of one album. Favorites that came by themselves do not change what the user chose.
    public init(album downloaded: [String], isComplete: Bool, stars: Set<String>, favorites: Set<String>, staying: Set<String>) {
        let ids = Set(downloaded)
        let part: Part = if isComplete {
            .everything
        } else if !stars.isEmpty, stars.isSubset(of: ids), ids.subtracting(stars).isSubset(of: staying) {
            .stars
        } else if ids.isSubset(of: favorites) {
            .favorites
        } else {
            .some
        }
        self.init(ids, staying: staying, part: part)
    }
}
