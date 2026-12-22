import BackwaterKit
import Foundation

extension AppModel {
    /// Searches the server, or what is on the device when the server has nothing or is out of reach.
    public func search(_ text: String) async -> SearchResults {
        for query in SearchQuery.candidates(for: text) {
            if !isOffline, let remote = try? await library.search(query), !remote.isEmpty { return remote }
            if Task.isCancelled { break }
            let local = localSearch(query)
            if !local.isEmpty { return local }
        }
        return SearchResults()
    }

    private func localSearch(_ text: String) -> SearchResults {
        SearchResults(
            artists: Array(visibleArtists.filter { $0.name.localizedStandardContains(text) }.prefix(12)),
            albums: Array(visibleAlbums.filter {
                $0.name.localizedStandardContains(text) || ($0.artist ?? "").localizedStandardContains(text)
            }.prefix(20)),
            songs: Array(downloads.index.allSongs.filter {
                $0.title.localizedStandardContains(text) || ($0.artist ?? "").localizedStandardContains(text)
            }.prefix(30))
        )
    }

    /// Names that speech recognition should expect: favorite and recent artists first, then the rest of the library.
    var spokenHints: [String] {
        let names = library.starred.artists.map(\.name)
            + (library.recentlyPlayed + library.recentlyAdded).compactMap(\.artist)
            + library.starred.albums.map(\.name)
            + visibleArtists.sorted { ($0.albumCount ?? 0) > ($1.albumCount ?? 0) }.map(\.name)
        var seen = Set<String>()
        return Array(names.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(100))
    }
}
