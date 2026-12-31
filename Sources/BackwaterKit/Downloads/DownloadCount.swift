import Foundation

/// How many songs of an album, an artist or a playlist are on the device, and how many of them stay when the rest is removed.
public struct DownloadCount: Equatable, Sendable {
    public var songs = 0
    public var staying = 0

    public var removable: Int { songs - staying }

    public init() {}

    /// Pass songs that are on the device. One that appears twice counts once.
    public init(_ downloaded: some Sequence<String>, staying: Set<String>) {
        let ids = Set(downloaded)
        songs = ids.count
        self.staying = staying.isEmpty ? 0 : ids.count(where: staying.contains)
    }
}
