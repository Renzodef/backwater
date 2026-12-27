import Foundation
import BackwaterKit

public struct AppPaths: Equatable, Sendable {
    public var support: URL
    public var caches: URL

    public init(support: URL, caches: URL) {
        self.support = support
        self.caches = caches
    }

    public static var standard: AppPaths {
        let manager = FileManager.default
        let support = (try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? manager.temporaryDirectory
        let caches = (try? manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? manager.temporaryDirectory
        return AppPaths(support: support.appending(path: "Backwater"), caches: caches.appending(path: "Backwater"))
    }

    public static func temporary() -> AppPaths {
        let root = FileManager.default.temporaryDirectory.appending(path: "backwater-\(UUID().uuidString)")
        return AppPaths(support: root.appending(path: "support"), caches: root.appending(path: "caches"))
    }

    /// Where a server keeps what is its own. The first one has no folder.
    func inside(_ folder: String?) -> AppPaths {
        guard let folder else { return self }
        return AppPaths(support: support.appending(path: folder), caches: caches.appending(path: folder))
    }

    var servers: URL { support.appending(path: "servers.json") }
    var profile: URL { support.appending(path: "profile.json") }
    var queue: URL { support.appending(path: "queue.json") }
    var pendingActions: URL { support.appending(path: "pending-actions.json") }
    var downloadIndex: URL { support.appending(path: "downloads/index.json") }
    var downloadJobs: URL { support.appending(path: "downloads/jobs.json") }
    var favoriteDownloads: URL { support.appending(path: "downloads/favorites.json") }
    var downloadFiles: URL { support.appending(path: "downloads/files") }
    var pinnedArtwork: URL { support.appending(path: "downloads/artwork") }
    var pinnedLyrics: URL { support.appending(path: "downloads/lyrics") }
    var apiCache: URL { caches.appending(path: "api") }
    var artworkCache: URL { caches.appending(path: "artwork") }
    var songsAhead: URL { caches.appending(path: "ahead") }
}
