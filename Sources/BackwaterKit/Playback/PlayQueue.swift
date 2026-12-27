import Foundation

public enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off
    case all
    case one

    public var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

public struct QueueItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var song: Song
    /// The playlist it was started from. A song that joins the queue from somewhere else has none.
    public var playlistID: String?
    /// Missing in queues that an older version saved.
    private var suggested: Bool?

    public init(id: UUID = UUID(), song: Song, playlistID: String? = nil, isSuggested: Bool = false) {
        self.id = id
        self.song = song
        self.playlistID = playlistID
        self.isSuggested = isSuggested
    }

    /// The app added it because it goes with the music before it. Nobody chose it.
    public internal(set) var isSuggested: Bool {
        get { suggested ?? false }
        set { suggested = newValue ? true : nil }
    }
}

public struct PlayQueue: Codable, Equatable, Sendable {
    public private(set) var items: [QueueItem] = []
    public private(set) var currentIndex: Int?
    public private(set) var isShuffled = false
    public var repeatMode: RepeatMode = .off
    private var originalOrder: [UUID] = []
    /// What a radio plays music like: a song, an album or an artist.
    public private(set) var radioID: String?

    public init() {}

    public var current: QueueItem? {
        guard let currentIndex, items.indices.contains(currentIndex) else { return nil }
        return items[currentIndex]
    }

    public var isEmpty: Bool { items.isEmpty }

    /// True when the song before or after belongs to the same album, so an album is playing in its own order.
    public var isPlayingAlbum: Bool {
        guard !isShuffled, let index = currentIndex, !items[index].isSuggested, let album = items[index].song.albumId else { return false }
        return [index - 1, index + 1].contains { items.indices.contains($0) && items[$0].song.albumId == album && !items[$0].isSuggested }
    }

    public var upNext: [QueueItem] {
        guard let currentIndex, currentIndex + 1 < items.count else { return [] }
        return Array(items[(currentIndex + 1)...])
    }

    public var history: [QueueItem] {
        guard let currentIndex, currentIndex > 0 else { return [] }
        return Array(items[..<currentIndex])
    }

    public var nextAutomatic: QueueItem? {
        guard let currentIndex else { return nil }
        switch repeatMode {
        case .one:
            return items[currentIndex]
        case .all:
            return items[(currentIndex + 1) % items.count]
        case .off:
            return currentIndex + 1 < items.count ? items[currentIndex + 1] : nil
        }
    }

    /// What plays next by itself. When one song repeats, that is the song itself.
    public func upcoming(_ count: Int) -> [QueueItem] {
        guard let currentIndex else { return [] }
        return switch repeatMode {
        case .one: [items[currentIndex]]
        case .all: Array((upNext + items[..<currentIndex]).prefix(count))
        case .off: Array(upNext.prefix(count))
        }
    }

    /// Without a place to start, shuffled songs begin with any of them and others with the first.
    public mutating func replace(with songs: [Song], startAt index: Int? = nil, shuffled: Bool = false, playlistID: String? = nil) {
        var generator = SystemRandomNumberGenerator()
        replace(with: songs, startAt: index, shuffled: shuffled, playlistID: playlistID, using: &generator)
    }

    public mutating func replace<G: RandomNumberGenerator>(with songs: [Song], startAt index: Int? = nil,
                                                           shuffled: Bool = false, playlistID: String? = nil,
                                                           using generator: inout G) {
        items = songs.map { QueueItem(song: $0, playlistID: playlistID) }
        originalOrder = items.map(\.id)
        isShuffled = false
        radioID = nil
        let first = index ?? (shuffled ? items.indices.randomElement(using: &generator) : nil) ?? 0
        currentIndex = items.isEmpty ? nil : min(max(first, 0), items.count - 1)
        if shuffled { setShuffled(true, using: &generator) }
    }

    @discardableResult
    public mutating func advance(automatic: Bool = false) -> QueueItem? {
        guard let currentIndex, !items.isEmpty else { return nil }
        if automatic, repeatMode == .one { return items[currentIndex] }
        if currentIndex + 1 < items.count {
            self.currentIndex = currentIndex + 1
        } else if repeatMode == .all || (!automatic && repeatMode == .one) {
            self.currentIndex = 0
        } else {
            return nil
        }
        return current
    }

    @discardableResult
    public mutating func goBack() -> QueueItem? {
        guard let currentIndex, !items.isEmpty else { return nil }
        if currentIndex > 0 {
            self.currentIndex = currentIndex - 1
        } else if repeatMode == .all {
            self.currentIndex = items.count - 1
        }
        return current
    }

    @discardableResult
    public mutating func jump(to id: UUID) -> QueueItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        currentIndex = index
        return current
    }

    public mutating func playNext(_ songs: [Song], playlistID: String? = nil) {
        let new = songs.map { QueueItem(song: $0, playlistID: playlistID) }
        guard let currentIndex else {
            items = new
            originalOrder = new.map(\.id)
            self.currentIndex = new.isEmpty ? nil : 0
            return
        }
        items.insert(contentsOf: new, at: currentIndex + 1)
        let anchor = originalOrder.firstIndex(of: items[currentIndex].id).map { $0 + 1 } ?? originalOrder.count
        originalOrder.insert(contentsOf: new.map(\.id), at: anchor)
    }

    /// After everything that was chosen. Music that the app suggested comes later.
    public mutating func append(_ songs: [Song], playlistID: String? = nil) {
        let new = songs.map { QueueItem(song: $0, playlistID: playlistID) }
        let suggestion = upNext.first(where: \.isSuggested)?.id
        items.insert(contentsOf: new, at: items.firstIndex { $0.id == suggestion } ?? items.count)
        originalOrder.insert(contentsOf: new.map(\.id), at: originalOrder.firstIndex { $0 == suggestion } ?? originalOrder.count)
        if currentIndex == nil, !items.isEmpty { currentIndex = 0 }
    }

    // MARK: Similar music

    /// Adds music that goes with the queue behind everything else.
    public mutating func suggest(_ songs: [Song]) {
        guard currentIndex != nil else { return }
        let new = songs.map { QueueItem(song: $0, isSuggested: true) }
        items += new
        originalOrder += new.map(\.id)
    }

    public mutating func removeSuggestions() {
        remove(ids: Set(upNext.filter(\.isSuggested).map(\.id)))
    }

    /// Only this song is left, and music like `id` follows it. A song that is playing already goes on.
    public mutating func startRadio(with song: Song, like id: String) {
        let playing = current.flatMap { $0.song.id == song.id ? $0 : nil }
        items = [playing ?? QueueItem(song: song)]
        originalOrder = items.map(\.id)
        currentIndex = 0
        isShuffled = false
        repeatMode = .off
        radioID = id
    }

    public mutating func remove(id: UUID) {
        remove(ids: [id])
    }

    /// When the current song goes too, the one after it takes its place.
    public mutating func remove(ids: Set<UUID>) {
        let before = history.filter { !ids.contains($0.id) }.count
        items.removeAll { ids.contains($0.id) }
        originalOrder.removeAll { ids.contains($0) }
        currentIndex = currentIndex == nil || items.isEmpty ? nil : min(before, items.count - 1)
    }

    public mutating func moveUpNext(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard let currentIndex else { return }
        let base = currentIndex + 1
        var tail = Array(items[base...])
        let moving = source.sorted().filter { tail.indices.contains($0) }
        guard !moving.isEmpty else { return }
        let moved = moving.map { tail[$0] }
        let shift = moving.filter { $0 < destination }.count
        for index in moving.reversed() { tail.remove(at: index) }
        tail.insert(contentsOf: moved, at: min(max(destination - shift, 0), tail.count))
        // A suggestion that was put before chosen music is wanted.
        if let last = tail.lastIndex(where: { !$0.isSuggested }) {
            for index in tail.indices.prefix(last) { tail[index].isSuggested = false }
        }
        items.replaceSubrange(base..., with: tail)
        if !isShuffled { originalOrder = items.map(\.id) }
    }

    /// Brings upcoming songs to the front of what plays next, or behind everything else. They keep their order.
    public mutating func moveUpNext(ids: Set<UUID>, toEnd: Bool) {
        let upNext = upNext
        let moving = upNext.indices.filter { ids.contains(upNext[$0].id) }
        let end = moving.contains { upNext[$0].isSuggested } ? nil : upNext.firstIndex(where: \.isSuggested)
        moveUpNext(fromOffsets: IndexSet(moving), toOffset: toEnd ? end ?? upNext.count : 0)
    }

    public mutating func clearUpNext() {
        guard let currentIndex else { return }
        let removed = Set(items[(currentIndex + 1)...].map(\.id))
        items.removeSubrange((currentIndex + 1)...)
        originalOrder.removeAll { removed.contains($0) }
    }

    public mutating func setShuffled(_ shuffled: Bool) {
        var generator = SystemRandomNumberGenerator()
        setShuffled(shuffled, using: &generator)
    }

    public mutating func setShuffled<G: RandomNumberGenerator>(_ shuffled: Bool, using generator: inout G) {
        guard shuffled != isShuffled else { return }
        isShuffled = shuffled
        guard let currentIndex else { return }
        let playing = items[currentIndex]
        if shuffled {
            // Suggestions that were heard stay behind the music, and the others after everything that was chosen.
            let heard = history.filter(\.isSuggested)
            let coming = upNext.filter(\.isSuggested)
            var rest = items.filter { !$0.isSuggested && $0.id != playing.id }
            rest.shuffle(using: &generator)
            items = heard + [playing] + rest + coming
            self.currentIndex = heard.count
        } else {
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            items = originalOrder.compactMap { byID[$0] }
            self.currentIndex = items.firstIndex { $0.id == playing.id }
        }
    }

    public mutating func updateSong(_ song: Song) {
        for index in items.indices where items[index].song.id == song.id {
            items[index].song = song
        }
    }
}

/// The queue that the server keeps for a user, whichever app saved it last.
public struct SavedQueue: Equatable, Sendable {
    public var songs: [Song]
    public var currentID: String?
    public var position: TimeInterval
    public var changed: Date?
    /// The name of the app that saved it.
    public var changedBy: String?
}
