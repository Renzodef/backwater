import BackwaterKit
import Foundation

/// Downloading a whole album, or only some of its songs.
extension AppModel {
    /// What can still be downloaded of an album, the whole of it first. Pass its stars once they are known, also when there are none.
    func downloadChoices(of album: Album, stars: Set<String>? = nil) -> [DownloadCount.Part] {
        guard !isOffline, !downloadCount(of: album).isComplete else { return [] }
        guard !downloads.arriving.contains(where: { $0.albumId == album.id }) else { return [.everything] }
        var choices = [DownloadCount.Part.everything]
        let here = downloads.lists.songIDs
        let chosen = downloads.index.starSongs[album.id] ?? []
        let hasStars = !chosen.isEmpty && chosen.isSubset(of: here) && stars?.isSubset(of: chosen) != false
        if preferences.popularSongs, stars?.isEmpty != true, !hasStars { choices.append(.stars) }
        // With the setting on they come by themselves.
        if !preferences.downloadFavorites, favorites(of: album).contains(where: { !here.contains($0.id) }) { choices.append(.favorites) }
        return choices
    }

    func favorites(of album: Album) -> [Song] { library.starred.songs.filter { $0.albumId == album.id } }

    func download(_ part: DownloadCount.Part, of album: Album) async {
        switch part {
        case .everything, .starsAndFavorites, .some: await download(album: album)
        case .favorites: await download(songs: favorites(of: album))
        case .stars: await downloadStars(of: album)
        }
    }

    /// Finds the stars first when nobody has opened the album yet.
    private func downloadStars(of album: Album) async {
        guard let detail = try? await library.albumDetail(id: album.id) else { return }
        starSearches += 1
        let found = await popularSongs(of: detail.songs, on: detail.album)
        starSearches -= 1
        switch found {
        case .songs(let ids):
            let songs = detail.songs.filter { ids.contains($0.id) }
            await askIfFull(for: songs) { await $0.download(stars: songs, of: detail) }
        case .missing(let obstacle):
            library.notice = String(localized: obstacle.message)
        case nil:
            break
        }
    }

    private func download(stars songs: [Song], of detail: AlbumDetail) async {
        releaseFavorites(songs: songs)
        downloads.download(stars: songs, of: detail.album)
        _ = await library.keepListens(of: detail.songs, on: detail.album)
        await library.cacheLyrics(for: songs)
    }
}
