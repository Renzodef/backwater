import BackwaterKit

/// What can be done with several albums, artists or songs at once.
extension AppModel {
    // MARK: Counting

    func downloadCount(of items: Selection.Items) -> DownloadCount {
        switch items {
        case .albums(let albums): downloadCount(of: albums)
        case .artists(let artists): downloadCount(of: downloads.lists.albums.by(artists))
        case .songs(let songs): downloadCount(of: songs)
        }
    }

    // MARK: Songs

    /// In the order of the page, and album by album.
    func songs(of items: Selection.Items) async -> [Song] {
        switch items {
        case .albums(let albums): await inOrder(albums) { await $0.songs(of: $1) }.flatMap(\.self)
        case .artists(let artists):
            // A song by two of them comes once.
            await inOrder(artists) { await $0.songs(of: $1) }.flatMap(\.self).withoutRepeats
        case .songs(let songs): songs
        }
    }

    // MARK: Downloads

    func download(_ items: Selection.Items) async {
        switch items {
        case .songs(let songs): await download(songs: songs)
        case .albums(let albums): await download(albums: albums)
        case .artists(let artists):
            let details = await inOrder(artists) { try? await $0.library.artistDetail(id: $1.id) }
            await download(albums: details.flatMap { $0?.albums ?? [] }.withoutRepeats, isComplete: !details.contains(nil))
        }
    }

    /// Asks about the space once, for all of them together.
    private func download(albums: [Album], isComplete: Bool = true) async {
        let details = await inOrder(albums) { try? await $0.library.albumDetail(id: $1.id) }
        if !isComplete || details.contains(nil) { library.notice = String(localized: "Not everything could be loaded from the server.") }
        let found = details.compactMap(\.self)
        await askIfFull(for: found.flatMap(\.songs)) { await $0.download(found) }
    }

    /// Asks once, and `finish` follows only when the answer is yes.
    func askToRemoveDownloads(of items: Selection.Items, finish: @escaping () -> Void = {}) {
        removalQuestion = RemovalQuestion(count: downloadCount(of: items)) { model in
            model.removeDownloads(of: items)
            finish()
        }
    }

    func removeDownloads(of items: Selection.Items) {
        switch items {
        case .albums(let albums): removeDownloads(of: albums)
        case .artists(let artists):
            // Also albums that are still on their way, which only the library knows.
            removeDownloads(of: (downloads.lists.albums + library.albums).by(artists))
        case .songs(let songs): downloads.remove(songIDs: songs.filter { !stays($0) }.map(\.id))
        }
    }

    // MARK: Many at once

    /// A few at a time, because someone waits for it, and in the order they were given.
    private func inOrder<Item: Sendable, Value: Sendable>(_ items: [Item], _ load: @escaping @MainActor (AppModel, Item) async -> Value) async -> [Value] {
        var results: [Int: Value] = [:]
        await withTaskGroup(of: (Int, Value).self) { group in
            for (index, item) in items.enumerated() {
                if index >= 4, let (done, value) = await group.next() { results[done] = value }
                group.addTask { (index, await load(self, item)) }
            }
            for await (done, value) in group { results[done] = value }
        }
        return items.indices.compactMap { results[$0] }
    }
}

private extension Array<Album> {
    func by(_ artists: [Artist]) -> [Album] {
        let ids = Set(artists.map(\.id))
        return filter { album in album.artistId.map(ids.contains) == true || album.artists?.contains { ids.contains($0.id) } == true }
    }
}

private extension Array where Element: Identifiable {
    var withoutRepeats: [Element] {
        var seen: Set<Element.ID> = []
        return filter { seen.insert($0.id).inserted }
    }
}
