import BackwaterKit
import Foundation

/// Requests that an assistant left on the server, for example "play this" or "download that".
extension AppModel {
    /// Everybody shares the account of the demo server, so nobody there may decide what plays here.
    private static let publicServers = ["demo.navidrome.org"]

    private var takesRequests: Bool {
        phase == .ready && !isPreview && !isOffline && !Self.publicServers.contains(activeURL?.host() ?? "")
    }

    /// Without a reason to stay awake the app sleeps soon after it leaves the screen.
    private var isAwake: Bool { !isInBackground || player.intendsToPlay || isCarPlayConnected }

    /// Asking costs little, but on a mobile network every question wakes the antenna, and other bookmarks make the answer longer.
    private var requestPause: Duration {
        let pause = !isInBackground ? 5 : isOnExpensiveNetwork || ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 10
        return .seconds(max(pause, bookmarkCount))
    }

    func startRequestLoop() {
        guard requestLoop == nil, !isPreview else { return }
        requestLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = self?.requestPause else { return }
                try? await Task.sleep(for: pause)
                await self?.readRequests()
            }
        }
    }

    /// For an automation that starts the app in the background when a notification says that something waits.
    public func carryOutRequests() async throws {
        guard await readyForRequest() else { throw MusicActionError.signedOut }
        // Another look may have begun just before. The music has to start while this one still keeps the app awake.
        while isReadingRequests { try await Task.sleep(for: .milliseconds(100)) }
        await readRequests(isLooking: true, isCalled: true)
    }

    /// Where no assistant is used, only a sync or the return to the app looks whether there is one now.
    func readRequests(isLooking: Bool = false, isCalled: Bool = false) async {
        guard takesRequests, isCalled || isAwake, isLooking || hasAssistant, !isReadingRequests, let client = library.client else { return }
        isReadingRequests = true
        defer { isReadingRequests = false }
        guard var bookmarks = try? await client.bookmarks(), library.client?.credentials == client.credentials else { return }
        let comments = bookmarks.map(\.comment)
        let all = AssistantBox.requests(in: comments)
        hasAssistant = all != nil
        bookmarkCount = comments.count
        guard let all else { return }
        var handled = Set(all.map(\.id))
        for request in AssistantBox.open(all, handled: preferences.handledRequests, device: ThisDevice.kind.lowercased())
        where await !carryOut(request, among: &bookmarks) { handled.remove(request.id) }
        guard library.client?.credentials == client.credentials else { return }
        preferences.handledRequests = handled
        if isClosing { finishClosing() }
        if isLooking, let style = AssistantBox.push(in: comments) { await offerPush(style, among: bookmarks) }
    }

    /// False when the server went away in the middle or the music may not start yet, so it is worth another try.
    private func carryOut(_ request: AssistantRequest, among bookmarks: inout [SongBookmark]) async -> Bool {
        do {
            switch request.action {
            case .refresh: await library.refreshHome(quietly: true)
            case .download: for music in request.music { try await download(music) }
            case .play(let place, let isShuffled): try await play(request, place, isShuffled: isShuffled)
            case .control(let control):
                let time = BackgroundTime("answer")
                defer { time.end() }
                await leave(try await carryOut(control, as: request.id), among: &bookmarks)
            }
        } catch SubsonicError.unreachable {
            return false
        } catch is NoSoundAllowed {
            return false
        } catch {
            // What was deleted in the meantime cannot be played or downloaded later either.
        }
        return true
    }

    private func play(_ request: AssistantRequest, _ place: AssistantRequest.Place, isShuffled: Bool) async throws {
        var songs: [Song] = []
        var playlistID: String?
        for music in request.music {
            let found = try await self.songs(of: music)
            songs += found.songs
            playlistID = request.music.count == 1 ? found.playlistID : nil
        }
        guard !songs.isEmpty else { return }
        let isRecent = Date().timeIntervalSince(request.date) < AssistantBox.startsWithin
        // The system may forbid an app that a notification woke to begin with music. The request then waits until someone opens it.
        if isRecent, place == .now || player.queue.isEmpty, !player.hooks.mayStart() { throw NoSoundAllowed() }
        switch place {
        case .now where isRecent:
            player.play(songs, shuffled: isShuffled, playlistID: playlistID)
        case .next where isRecent || !player.queue.isEmpty, .last where isRecent || !player.queue.isEmpty:
            if isShuffled { songs.shuffle() }
            if place == .next { player.playNext(songs, playlistID: playlistID) } else { player.playLast(songs, playlistID: playlistID) }
        default:
            // Whoever opens the app later may want something else by now, and music that plays already goes on.
            guard !player.intendsToPlay else { return }
            queueElsewhere = QueueElsewhere(songs: songs, index: 0, position: 0, client: request.sender ?? String(localized: "an assistant"), changed: request.date,
                                            asked: .init(isShuffled: isShuffled, playlistID: playlistID))
        }
    }

    func songs(of music: MusicReference) async throws -> (songs: [Song], playlistID: String?) {
        switch music {
        case .song(let id): return ([try await song(id: id)], nil)
        case .album(let id): return (try await library.albumDetail(id: id).songs, nil)
        case .artist(let id): return (await library.songs(forArtist: try await library.artistDetail(id: id).artist), nil)
        case .playlist(let id):
            let detail = try await library.playlistDetail(id: id)
            return (sorted(detail.songs, in: detail.playlist), id)
        case .favorites: return (sorted(library.starred.songs, in: library.favorites), Playlist.favoritesID)
        }
    }

    func song(id: String) async throws -> Song {
        guard let client = library.client else { throw SubsonicError.unreachable("") }
        return try await client.song(id: id)
    }

    /// Nobody may be there to answer a question. What does not fit waits in the line, and the app shows it.
    func download(_ music: MusicReference) async throws {
        switch music {
        case .song(let id): await download([try await song(id: id)])
        case .album(let id): await download(try await library.albumDetail(id: id))
        case .artist(let id): for album in try await library.artistDetail(id: id).albums { await download(try await library.albumDetail(id: album.id)) }
        case .playlist(let id): await download(try await library.playlistDetail(id: id))
        case .favorites: setDownloadsFavorites(true)
        }
    }
}
