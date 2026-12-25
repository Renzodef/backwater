import BackwaterKit
import Foundation

public struct StorageUse: Equatable, Sendable {
    public var covers: Int64 = 0
    public var library: Int64 = 0
}

extension AppModel {
    public func storageUse() async -> StorageUse {
        async let covers = DiskCache(directory: paths.artworkCache).size()
        async let library = DiskCache(directory: paths.apiCache).size()
        return await StorageUse(covers: covers, library: library)
    }

    public func clearCovers() async {
        await artwork.clearCache()
        artworkRevision += 1
        player.reloadArtwork()
    }

    /// Fetches every cover again, including the ones kept with downloads.
    public func refreshCovers() async {
        guard !isOffline, !isRefreshingCovers else { return }
        isRefreshingCovers = true
        defer { isRefreshingCovers = false }
        let failures = await artwork.refreshPinned(ids: downloads.index.coverIDs)
        await clearCovers()
        // A changed cover can have a new identifier, and only the library knows it.
        let isLibraryFresh = await sync(.automatic)
        coverRefreshFailed = failures > 0 || !isLibraryFresh
    }

    public func setCoverLimit(_ limit: CoverCacheLimit) async {
        preferences.coverLimit = limit
        await artwork.setLimit(limit.bytes)
    }

    /// Everything that comes back from the server by itself.
    public func clearCache() async {
        await clearCovers()
        await clearLibraryData()
    }

    public func clearLibraryData() async {
        await DiskCache(directory: paths.apiCache).removeAll()
        await sync(.automatic)
    }

    public func removeAllDownloads() async {
        downloads.removeAll()
        if preferences.downloadFavorites {
            favoriteDownloads.removedAll(library.starred)
            try? await favoritesStore.save(favoriteDownloads)
        }
        await library.removeKept()
    }
}
