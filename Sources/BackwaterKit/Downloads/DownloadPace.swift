import Foundation

extension Song {
    /// How long the server probably needs to send this song, at about a megabyte a second. Songs that the system
    /// has to fetch while the app sleeps begin this far apart, so that they do not reach the server together.
    public var downloadPace: TimeInterval {
        min(max(Double(size ?? 20_000_000) / 1_000_000, 5), 60)
    }
}
