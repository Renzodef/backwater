import BackwaterKit
import Foundation

/// Which downloads there are, which of them stay, and how the others go.
extension AppModel {
    /// While favorites are downloaded by themselves, only taking the heart away removes them.
    var stayingSongs: Set<String> { preferences.downloadFavorites ? library.starredSongs : [] }

    func stays(_ song: Song) -> Bool { preferences.downloadFavorites && library.starredSongs.contains(song.id) }

    // MARK: Counting

    var downloadCount: DownloadCount { DownloadCount(downloads.lists.songIDs, staying: stayingSongs) }

    func downloadCount(of album: Album) -> DownloadCount {
        let lists = downloads.lists
        return DownloadCount(album: lists.songIDsByAlbum[album.id] ?? [], isComplete: lists.completeAlbumIDs.contains(album.id),
                             stars: downloads.index.starSongs[album.id] ?? [], favorites: library.starredSongs, staying: stayingSongs)
    }

    func downloadCount(of albums: [Album]) -> DownloadCount {
        let lists = downloads.lists
        return DownloadCount(albums.flatMap { lists.songIDsByAlbum[$0.id] ?? [] }, staying: stayingSongs)
    }

    func downloadCount(of songs: [Song]) -> DownloadCount {
        let ids = downloads.lists.songIDs
        return DownloadCount(songs.lazy.map(\.id).filter(ids.contains), staying: stayingSongs)
    }

    /// Without asking the server only favorites and downloaded playlists are known. For any other this is zero.
    func downloadCount(of playlist: Playlist) -> DownloadCount {
        if playlist.isFavorites { return downloadCount(ofPlaylistWith: library.starred.songs) }
        let songIDs = downloads.index.playlistSongs[playlist.id] ?? []
        let here = songIDs.filter(downloads.lists.songIDs.contains)
        return DownloadCount(here, staying: stayingSongs, part: here.count >= max(songIDs.count, playlist.songCount ?? 0) ? .everything : .some)
    }

    /// Pass all songs of the playlist.
    func downloadCount(ofPlaylistWith songs: [Song]) -> DownloadCount {
        var count = downloadCount(of: songs)
        if downloads.isComplete(songs) { count.part = .everything }
        return count
    }

    // MARK: Removing

    func askToRemoveDownloads(of album: Album) {
        removalQuestion = RemovalQuestion(count: downloadCount(of: album)) { $0.removeDownloads(of: album) }
    }

    func askToRemoveDownloads(of playlist: PlaylistDetail) {
        guard playlist.playlist.isFavorites, preferences.downloadFavorites else {
            removalQuestion = RemovalQuestion(count: downloadCount(of: playlist.songs)) { $0.removeDownloads(of: playlist) }
            return
        }
        removalQuestion = RemovalQuestion(scope: .favorites, count: downloadCount(of: playlist.songs)) { $0.removeFavoriteDownloads() }
    }

    func askToRemoveAllDownloads() {
        removalQuestion = RemovalQuestion(scope: .everything, count: downloadCount) { model in Task { await model.removeAllDownloads() } }
    }

    func removeDownloads(of album: Album) { removeDownloads(of: [album]) }

    func removeDownloads(of albums: [Album]) {
        downloads.remove(albums: albums, keeping: stayingSongs)
        let ids = Set(albums.map(\.id))
        ownStaying(downloads.known.filter { song in song.albumId.map(ids.contains) == true })
    }

    func removeDownloads(of playlist: PlaylistDetail) {
        downloads.remove(playlist: playlist, keeping: stayingSongs)
        ownStaying(playlist.songs)
    }

    public func removeAllDownloads() async {
        let staying = stayingSongs
        guard downloads.known.contains(where: { staying.contains($0.id) }) else {
            downloads.removeAll()
            if preferences.downloadFavorites {
                favoriteDownloads.removedAll(library.starred)
                try? await favoritesStore.save(favoriteDownloads)
            }
            await library.removeKept()
            return
        }
        downloads.removeAll(keeping: staying)
        favoriteDownloads.removedAll(library.starred)
        ownStaying(downloads.known)
    }

    /// Stops what is still on its way. What has arrived stays, and favorites keep coming unless nothing else is left to stop.
    func cancelDownloads(of album: Album) {
        let arriving = downloads.arriving.filter { $0.albumId == album.id }
        let others = arriving.filter { !stays($0) }
        downloads.cancel(album: album, songIDs: (others.isEmpty ? arriving : others).map(\.id))
        ownStaying(arriving)
    }

    /// Only the heart holds them now, so they go with it.
    private func ownStaying(_ songs: [Song]) {
        var updated = favoriteDownloads
        updated.own(songs.filter { stays($0) && !downloads.isUnknown($0) })
        favoriteDownloads = updated
        Task { try? await favoritesStore.save(updated) }
    }
}
