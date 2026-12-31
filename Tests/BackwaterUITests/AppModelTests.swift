import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
protocol AppModelTesting {}

extension AppModelTesting {
    func signedIn(_ server: FakeServer, listenBrainz: ListenBrainz = ListenBrainz(userAgent: "test")) async throws -> AppModel {
        let model = AppModel(paths: .temporary(), secrets: MemorySecretStore(),
                             defaults: UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!, backgroundDownloads: false,
                             listenBrainz: listenBrainz)
        model.player.isMuted = true
        try await model.signIn(remote: server.url, local: "", username: "listener", password: "one")
        await eventually { model.preferences.lastSync != nil }
        return model
    }

    /// Waits for something that happens in the background, up to ten seconds.
    @discardableResult
    func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}

@MainActor
@Suite struct AppModelTests: AppModelTesting {
    private func shade(_ artwork: LoadedArtwork?) -> Double { artwork?.palette.colors.first?.x ?? -1 }

    @Test func syncsNewAlbumsAndReportsFailures() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        #expect(model.library.albums.count == 2)
        server.update { $0.albums.append("a3") }
        #expect(await model.sync(.automatic))
        #expect(model.library.albums.count == 3)

        // Two calls at the same time share one sync.
        let before = server.count("getArtists")
        async let first = model.sync(.automatic)
        async let second = model.sync(.automatic)
        _ = await (first, second)
        #expect(server.count("getArtists") == before + 1)

        let lastSync = model.preferences.lastSync
        server.update { $0.isDown = true }
        #expect(await model.sync(.automatic) == false)
        #expect(model.lastSyncFailed)
        #expect(model.preferences.lastSync == lastSync)
        #expect(model.library.albums.count == 3)
        await model.syncNow()
        #expect(!model.isReachable)

        server.update { $0.isDown = false }
        await model.syncNow()
        #expect(model.isReachable)
        #expect(!model.lastSyncFailed)
    }

    @Test func syncsAgainOnlyWhenItIsDue() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let before = server.count("getArtists")
        await model.syncIfDue(after: AppModel.syncInterval)
        #expect(server.count("getArtists") == before)
        model.lastSyncAttempt = Date(timeIntervalSinceNow: -AppModel.syncInterval - 1)
        await model.syncIfDue(after: AppModel.syncInterval)
        #expect(server.count("getArtists") == before + 1)
    }

    @Test func changesThePasswordAndKeepsDownloads() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { model.downloads.index.count == 2 })

        server.update { $0.token = "changed" }
        await model.refreshConnection()
        // The network monitor may be checking at the same moment, and then its answer counts.
        #expect(await eventually { model.isSignInRefused })
        await #expect(throws: SubsonicError.wrongCredentials) {
            try await model.updateAccount(remote: server.url, local: "", password: "wrong")
        }
        await #expect(throws: SubsonicError.invalidServerURL) {
            try await model.updateAccount(remote: "", local: "", password: "")
        }

        server.update { $0.token = nil }
        try await model.updateAccount(remote: server.url, local: "", password: "two")
        #expect(!model.isSignInRefused)
        #expect(model.isReachable)
        #expect(model.downloads.index.count == 2)
        let stored = try #require(model.secrets.read(account: model.profile!.id.uuidString))
        let credentials = try JSONDecoder().decode(SubsonicCredentials.self, from: stored)
        #expect(credentials == SubsonicCredentials(username: "listener", password: "two", salt: credentials.salt))
    }

    @Test func keepsFavoritesOnTheDevice() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11"] }
        let model = try await signedIn(server)
        #expect(model.downloads.index.count == 0)
        model.setDownloadsFavorites(true)
        #expect(await eventually { model.downloads.index.contains("a11") })

        model.library.toggleStar(song: Song(id: "a21", title: "Song", albumId: "a2", suffix: "wav"))
        #expect(await eventually { model.downloads.index.contains("a21") })

        // Without the heart the song goes at the next sync.
        await eventually { server.count("star") == 1 }
        server.update { $0.starredSongs = ["a21"] }
        await model.sync(.automatic)
        #expect(await eventually { !model.downloads.index.contains("a11") })
        #expect(model.downloads.index.contains("a21"))

        // While the setting is on nothing else removes it, and what was removed without it does not come back.
        await model.removeAllDownloads()
        #expect(model.downloads.index.contains("a21"))
        model.setDownloadsFavorites(false)
        await model.removeAllDownloads()
        await model.sync(.automatic)
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.downloads.index.count == 0)
        #expect(model.downloads.activeCount == 0)
    }

    @Test func refreshesCoversOfTheLibraryAndOfDownloads() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(abs(shade(await model.artwork.artwork(id: "cover-a1", size: .medium)) - 0.2) < 0.05)
        #expect(abs(shade(await model.artwork.artwork(id: "cover-a2", size: .medium)) - 0.2) < 0.05)
        #expect(await model.storageUse().covers > 0)

        server.update { $0.coverShade = 0.8 }
        #expect(abs(shade(await model.artwork.artwork(id: "cover-a2", size: .medium)) - 0.2) < 0.05)
        let revision = model.artworkRevision
        await model.refreshCovers()
        #expect(!model.coverRefreshFailed)
        #expect(model.artworkRevision == revision + 1)
        #expect(abs(shade(await model.artwork.artwork(id: "cover-a1", size: .medium)) - 0.8) < 0.05)
        #expect(abs(shade(await model.artwork.artwork(id: "cover-a2", size: .medium)) - 0.8) < 0.05)

        // Without a server, a downloaded cover is still there after clearing the cache.
        server.update { $0.isDown = true }
        await model.clearCovers()
        #expect(abs(shade(await model.artwork.artwork(id: "cover-a1", size: .medium)) - 0.8) < 0.05)
        #expect(await model.artwork.artwork(id: "cover-a2", size: .medium) == nil)
    }

    // MARK: What is on its way

    @Test func listsWhatIsOnItsWayInOrder() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        server.update { $0.delays = ["stream": 1, "download": 1] }
        await model.download(album: Album(id: "a2", name: "Album a2"))
        await model.download(album: Album(id: "a1", name: "Album a1"))
        let downloads = model.downloads
        #expect(downloads.arriving.map(\.id) == ["a21", "a22", "a11", "a12"])
        #expect(downloads.overallProgress < 0.5)
        downloads.cancel(songID: "a22")
        #expect(downloads.arriving.map(\.id) == ["a21", "a11", "a12"])
        #expect(await eventually { downloads.arriving.isEmpty })
        #expect(Set(downloads.index.songs.keys) == ["a21", "a11", "a12"])
        #expect(downloads.overallProgress == 0)
        #expect(downloads.failedSongs.isEmpty)
    }

    @Test func cancelsEverythingOnItsWay() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        model.downloads.firstPause = 0.02
        server.update { $0.broken = ["stream", "download"] }
        await model.download(album: Album(id: "a2", name: "Album a2"))
        #expect(await eventually { model.downloads.failedSongs.map(\.id) == ["a21", "a22"] })
        server.update { $0.broken = []; $0.delays = ["stream": 1, "download": 1] }
        await model.download(album: Album(id: "a1", name: "Album a1"))
        model.downloads.cancelAll()
        #expect(model.downloads.arriving.isEmpty)
        #expect(model.downloads.activeCount == 0)
        #expect(model.downloads.failedSongs.count == 2)
        model.downloads.retryFailed()
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(Set(model.downloads.index.songs.keys) == ["a21", "a22"])
    }

    @Test func downloadsTheFilesThatReplacedThoseThatFailed() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let album = Album(id: "a1", name: "Album a1")
        // The files are replaced between the wish and the download.
        let old = try await model.library.albumDetail(id: "a1")
        server.update { $0.renewedAlbums = ["a1"] }
        model.downloads.download(album: old)
        #expect(await eventually { model.downloads.failedSongs.map(\.id) == ["a11", "a12"] })
        model.downloads.retryFailed()
        #expect(await eventually { model.downloads.failedSongs.count == 2 && model.downloads.arriving.isEmpty })

        await model.retryFailedDownloads()
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(Set(model.downloads.index.songs.keys) == ["a11-new", "a12-new"])
        #expect(model.downloads.failedSongs.isEmpty && model.downloads.arriving.isEmpty)
        #expect(model.downloadCount(of: album).part == .everything)
    }

    @Test func aSyncFindsTheFilesThatReplacedThoseThatFailed() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let old = try await model.library.albumDetail(id: "a1")
        server.update { $0.renewedAlbums = ["a1"] }
        // One of them is there already under its new number.
        await model.download(songs: [try await model.library.albumDetail(id: "a1").songs[0]])
        model.downloads.download(stars: old.songs, of: old.album)
        #expect(await eventually { model.downloads.failedSongs.count == 2 && model.downloads.index.count == 1 })
        await model.sync(.automatic)
        #expect(await eventually { model.downloads.index.count == 2 && model.downloads.failedSongs.isEmpty })
        #expect(model.downloads.index.starSongs["a1"] == ["a11-new", "a12-new"])
    }

    private func manySongs(_ count: Int) -> [Song] {
        (0..<count).map { Song(id: "s\($0)", title: "Song \($0)", albumId: "a1", suffix: "wav") }
    }

    @Test func asksForAFewSongsAtATime() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let downloads = model.downloads
        server.update { $0.delays = ["stream": 0.6, "download": 0.6] }
        let songs = manySongs(18)
        // Nothing can arrive before the first pause of this test.
        downloads.download(songs)
        #expect(downloads.arriving.map(\.id) == songs.map(\.id))
        #expect(downloads.activeCount == 18)
        #expect(downloads.workingCount == DownloadManager.limit)

        model.appWillLeave()
        model.appEnteredBackground()
        #expect(downloads.workingCount == DownloadManager.backgroundLimit)
        model.appBecameActive()
        #expect(downloads.workingCount == DownloadManager.limit)
        #expect(downloads.arriving.map(\.id) == songs.map(\.id))

        // Stopping one makes room for the next.
        downloads.cancel(songID: "s0")
        #expect(downloads.workingCount == DownloadManager.limit)
        server.update { $0.delays = [:] }
        var most = 0
        #expect(await eventually {
            most = max(most, downloads.workingCount)
            return downloads.index.count == 17
        })
        #expect(most <= DownloadManager.limit)
        #expect(downloads.arriving.isEmpty)
        #expect(downloads.failed.isEmpty)

        downloads.download(Array(manySongs(30).suffix(10)))
        downloads.cancelAll()
        #expect(downloads.workingCount == 0)
        #expect(downloads.activeCount == 0)
    }

    @Test func asksForTheSongsInTheOrderOfTheList() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let downloads = model.downloads
        server.update { $0.delays = ["stream": 0.6, "download": 0.6] }
        // A playlist goes from album to album, but the list shows them one after another.
        func song(_ album: Int, _ track: Int) -> Song {
            Song(id: "s\(album)-\(track)", title: "Song \(track)", album: "Album \(album)", albumId: "m\(album)", track: track, suffix: "wav")
        }
        let playlist = (1...5).flatMap { track in (1...4).map { song($0, track) } }
        downloads.download(playlist)
        let listed = (1...4).flatMap { album in (1...5).map { song(album, $0).id } }
        #expect(downloads.arriving.map(\.id) == listed)
        #expect(downloads.arriving.byAlbum().flatMap(\.songs).map(\.id) == listed)
        func asked() -> Set<String> { Set(server.asked("stream") + server.asked("download")).filter { $0.hasPrefix("s") } }
        #expect(await eventually { asked().count >= DownloadManager.limit })
        #expect(asked() == Set(listed.prefix(DownloadManager.limit)))

        // A song of an album that is in the line already joins it there.
        downloads.download([song(2, 6), song(5, 1)])
        #expect(downloads.arriving.map(\.id).suffix(12) == ["s2-6"] + listed.suffix(10) + ["s5-1"])
        #expect(downloads.workingCount == DownloadManager.limit)
        // What comes to the top does not wait for what is loading further down.
        downloads.download([song(1, 0)])
        #expect(downloads.arriving.first?.id == "s1-0")
        #expect(downloads.workingCount == DownloadManager.limit + 1)
        downloads.cancelAll()
    }

    @Test(arguments: [true, false]) func waitsForAServerThatBrokeOff(isBehindAGate: Bool) async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let downloads = model.downloads
        downloads.firstPause = 3
        func set(isDown: Bool) { server.update { if isBehindAGate { $0.isGateAlone = isDown } else { $0.isDown = isDown } } }
        set(isDown: true)
        downloads.download(manySongs(18))
        #expect(await eventually { downloads.workingCount == 0 })
        // The first few broke off. The others were not even asked for.
        let asked = Set(server.asked("stream") + server.asked("download")).filter { $0.hasPrefix("s") }
        #expect(asked.count <= DownloadManager.limit)
        #expect(downloads.failed.isEmpty)
        #expect(downloads.arriving.count == 18)
        set(isDown: false)
        // By now the app may know that the server is away, and then it waits for its return.
        await model.refreshConnection()
        #expect(await eventually { downloads.index.count == 18 })
        #expect(downloads.failed.isEmpty)
    }

    // MARK: Space on the device

    /// Every song of the test server counts as 20 MB. The device has room for some of them.
    private func makeRoom(for count: Double, in model: AppModel) {
        let downloads = model.downloads
        downloads.room = { [unowned downloads] _ in Int64((count - Double(downloads.index.count)) * 20_000_000) }
    }

    @Test func asksBeforeADownloadThatDoesNotFit() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let downloads = model.downloads
        makeRoom(for: 1.5, in: model)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        let question = try #require(model.spaceQuestion)
        #expect(question.shortage == SpaceShortage(needed: 40_000_000, room: 30_000_000))
        #expect(downloads.arriving.isEmpty)
        #expect(downloads.index.pinnedAlbums.isEmpty)
        #expect(downloads.missingSpace == 0)

        // What fits comes anyway, and the rest stays in the line without counting as failed.
        model.spaceQuestion = nil
        await question.download()
        #expect(downloads.missingSpace == 10_000_000)
        #expect(await eventually { downloads.index.count == 1 && model.library.notice != nil })
        #expect(downloads.arriving.map(\.id) == ["a12"])
        #expect(downloads.workingCount == 0)
        #expect(downloads.failed.isEmpty)
        #expect(downloads.missingSpace == 10_000_000)

        // Told once. It goes on when someone comes back after making room.
        model.library.notice = nil
        downloads.goOn()
        #expect(model.library.notice == nil)
        makeRoom(for: 9, in: model)
        model.appBecameActive()
        #expect(await eventually { downloads.index.count == 2 })
        #expect(downloads.missingSpace == 0)
        #expect(downloads.arriving.isEmpty)
    }

    @Test func countsWhatIsOnItsWayAsTaken() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        server.update { $0.delays = ["stream": 1, "download": 1] }
        makeRoom(for: 3, in: model)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(model.spaceQuestion == nil)
        await model.download(album: Album(id: "a2", name: "Album a2"))
        #expect(model.spaceQuestion?.shortage == SpaceShortage(needed: 40_000_000, room: 20_000_000))
        // The same songs again need nothing.
        model.spaceQuestion = nil
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(model.spaceQuestion == nil)
        model.downloads.cancelAll()
        #expect(model.downloads.missingSpace == 0)
    }

    @Test func removingMusicMakesRoomForTheLine() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let downloads = model.downloads
        makeRoom(for: 2, in: model)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { downloads.index.count == 2 })
        // As for a heart or an assistant: nobody is asked.
        downloads.download([Song(id: "s1", title: "Song", albumId: "a2", suffix: "wav")])
        #expect(downloads.workingCount == 0)
        #expect(downloads.missingSpace == 20_000_000)
        #expect(model.library.notice != nil)
        downloads.remove(songIDs: ["a11"])
        #expect(await eventually { downloads.index.contains("s1") })
        #expect(downloads.missingSpace == 0)
    }

    @Test func aFullDeviceIsNoFaultOfTheSong() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let downloads = model.downloads
        downloads.firstPause = 60
        server.update { $0.delays = ["stream": 5, "download": 5] }
        downloads.download([Song(id: "s1", title: "Song", albumId: "a1", suffix: "wav")])
        let task = try #require(downloads.taskIdentifier(of: "s1"))
        downloads.finished("s1", taskIdentifier: task, temporaryFile: nil, error: "full", isRefused: false, isFull: true)
        #expect(downloads.failed.isEmpty)
        #expect(downloads.arriving.map(\.id) == ["s1"])
        #expect(downloads.missingSpace == 20_000_000)
        #expect(model.library.notice != nil)
        server.update { $0.delays = [:] }
        model.appBecameActive()
        #expect(await eventually { downloads.index.contains("s1") })
        #expect(downloads.missingSpace == 0)
    }

    @Test func openingTheAppHurriesWhatBeganInTheBackground() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        // Signing in may already have tried whether the server converts.
        try await Task.sleep(for: .milliseconds(500))
        let before = server.count("stream") + server.count("download")
        func askedFor() -> Int { server.count("stream") + server.count("download") - before }
        server.update { $0.delays = ["stream": 1, "download": 1] }
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { askedFor() == 2 })
        model.appBecameActive()
        try await Task.sleep(for: .milliseconds(200))
        #expect(askedFor() == 2)

        model.appEnteredBackground()
        await model.download(album: Album(id: "a2", name: "Album a2"))
        #expect(await eventually { askedFor() == 4 })
        model.appBecameActive()
        #expect(model.downloads.arriving.map(\.id).suffix(2) == ["a21", "a22"])
        #expect(await eventually { askedFor() == 6 })
        #expect(await eventually { model.downloads.index.count == 4 })
        #expect(model.downloads.arriving.isEmpty)
        #expect(model.downloads.failed.isEmpty)
    }

    // MARK: Favorites and downloads

    @Test func keepsWhatTheUserDownloadedWhenTheHeartGoes() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let first = Song(id: "a11", title: "Song", albumId: "a1", suffix: "wav")
        await model.download(songs: [first])
        #expect(await eventually { model.downloads.index.contains("a11") })
        model.setDownloadsFavorites(true)
        let second = Song(id: "a12", title: "Song", albumId: "a1", suffix: "wav")
        let third = Song(id: "a21", title: "Song", albumId: "a2", suffix: "wav")
        for song in [first, second, third] { model.library.toggleStar(song: song) }
        #expect(await eventually { model.downloads.index.count == 3 })

        // The third song is removed and downloaded again by hand.
        model.downloads.remove(songIDs: ["a21"])
        await model.download(songs: [third])
        #expect(await eventually { model.downloads.index.count == 3 })

        await eventually { server.count("star") == 3 }
        server.update { $0.starredSongs = [] }
        #expect(await model.sync(.automatic))
        #expect(await eventually { !model.downloads.index.contains("a12") })
        #expect(Set(model.downloads.index.songs.keys) == ["a11", "a21"])
    }

    @Test func aHeartDuringTheSyncDoesNotRemoveTheOthers() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11", "a12"] }
        let model = try await signedIn(server)
        model.setDownloadsFavorites(true)
        #expect(await eventually { model.downloads.index.count == 2 })

        // As after a launch without a stored copy: the list is empty until the server answers.
        model.library.setStarred(Starred())
        server.update { $0.delays["getStarred2"] = 0.4 }
        let before = server.count("getStarred2")
        let sync = Task { await model.sync(.automatic) }
        await eventually { server.count("getStarred2") > before }
        model.library.toggleStar(song: Song(id: "a21", title: "Song", albumId: "a2", suffix: "wav"))
        #expect(await sync.value)
        #expect(await eventually { model.downloads.index.contains("a21") })
        #expect(await eventually { model.library.starredSongs == ["a11", "a12", "a21"] })
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.downloads.index.count == 3)
    }

    @Test func onlyCancellingStopsFavoritesThatAreStillWaiting() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11", "a21"]; $0.delays = ["stream": 0.8, "download": 0.8] }
        let model = try await signedIn(server)
        model.setDownloadsFavorites(true)
        #expect(await eventually { model.downloads.activeCount == 2 })
        await model.removeAllDownloads()
        #expect(model.downloads.activeCount == 2)
        model.downloads.cancelAll()
        try await Task.sleep(for: .milliseconds(900))
        await model.sync(.automatic)
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.downloads.index.count == 0)
        #expect(model.downloads.activeCount == 0)
    }

    @Test func takingTheHeartAwayStopsADownloadThatIsStillWaiting() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        server.update { $0.delays = ["stream": 1.5, "download": 1.5] }
        model.setDownloadsFavorites(true)
        let song = Song(id: "a11", title: "Song", albumId: "a1", suffix: "wav")
        model.library.toggleStar(song: song)
        #expect(await eventually { model.downloads.activeCount == 1 })
        await eventually { server.count("star") == 1 }
        model.library.toggleStar(song: song)
        await eventually { server.count("unstar") == 1 }
        #expect(await model.sync(.automatic))
        #expect(await eventually { model.downloads.activeCount == 0 })
        try await Task.sleep(for: .milliseconds(1700))
        #expect(model.downloads.index.count == 0)
    }

    @Test func movesWaitingDownloadsToTheNewAddress() async throws {
        let old = try await FakeServer()
        let new = try await FakeServer()
        let model = try await signedIn(old)
        old.update { $0.delays = ["stream": 30, "download": 30] }
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(model.downloads.activeCount == 2)
        try await model.updateAccount(remote: new.url, local: "", password: "")
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(model.downloads.activeCount == 0)
        #expect(model.downloads.failed.isEmpty)
    }

    // MARK: Connection

    @Test func triesAgainSoonAfterAFailure() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        server.update { $0.isDown = true }
        await model.syncNow()
        #expect(!model.isReachable)
        server.update {
            $0.isDown = false
            $0.albums.append("a3")
        }
        await model.syncIfDue(after: AppModel.syncInterval)
        #expect(!model.isReachable)
        model.lastSyncAttempt = Date(timeIntervalSinceNow: -AppModel.syncRetry - 1)
        await model.syncIfDue(after: AppModel.syncInterval)
        #expect(model.isReachable)
        #expect(!model.lastSyncFailed)
        #expect(model.library.albums.count == 3)
    }

    @Test func offlineModeIsNotAFailedSync() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let attempt = model.lastSyncAttempt
        model.preferences.offlineMode = true
        #expect(await model.sync(.launch) == false)
        #expect(!model.lastSyncFailed)
        #expect(model.lastSyncAttempt == attempt)
        let before = server.count("getArtists")
        model.preferences.offlineMode = false
        await model.leftOfflineMode()
        #expect(server.count("getArtists") == before + 1)
    }

    @Test func showsTheStoredCopyWhilePlaysAreSent() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        model.preferences.offlineMode = true
        model.library.report(song: Song(id: "a11", title: "Song"), submission: true)
        model.preferences.offlineMode = false
        await model.library.reset(cache: model.library.cache)
        server.update { $0.delays["scrobble"] = 1 }
        let refresh = Task { await model.library.refreshHome() }
        await eventually { server.count("scrobble") == 1 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.library.recentlyAdded.count == 2)
        #expect(model.library.recentlyPlayed.count == 2)
        #expect(await refresh.value)
        #expect(server.count("scrobble") == 1)
    }

    @Test func signingInDoesNotWaitForTheOldServer() async throws {
        let old = try await FakeServer()
        let new = try await FakeServer()
        new.update { $0.albums = ["a1", "a2", "a3"] }
        let model = try await signedIn(old)
        old.update { $0.delays = ["getArtists": 30, "getAlbumList2": 30] }
        let before = old.count("getArtists")
        let stuck = Task { await model.sync(.automatic) }
        await eventually { old.count("getArtists") > before }
        await model.signOut()
        try await model.signIn(remote: new.url, local: "", username: "listener", password: "one")
        #expect(await eventually { model.library.albums.count == 3 && model.preferences.lastSync != nil })
        _ = await stuck.value
        #expect(!model.lastSyncFailed)
    }

    @Test func aNewAddressWithoutFavoritesKeepsDownloads() async throws {
        let old = try await FakeServer()
        let new = try await FakeServer()
        old.update { $0.starredSongs = ["a21", "a11"] }
        let model = try await signedIn(old)
        model.setDownloadsFavorites(true)
        #expect(await eventually { model.downloads.index.count == 2 })
        try await model.updateAccount(remote: new.url, local: "", password: "")
        #expect(await eventually { new.count("getStarred2") > 0 && !model.isSyncing && model.library.starredSongs.isEmpty })
        #expect(await model.sync(.automatic))
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.downloads.index.count == 2)
    }

    @Test func aHeartThatWasNotSentYetKeepsItsDownload() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        model.setDownloadsFavorites(true)
        server.update { $0.broken = ["star"] }
        model.library.toggleStar(song: Song(id: "a11", title: "Song", albumId: "a1", suffix: "wav"))
        #expect(await eventually { model.downloads.index.contains("a11") && server.count("star") > 0 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(await model.sync(.automatic) == false)
        #expect(model.library.starredSongs == ["a11"])
        server.update { $0.broken = [] }
        #expect(await model.sync(.automatic))
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.library.starredSongs == ["a11"])
        #expect(model.downloads.index.contains("a11"))
    }

    @Test func waitsLongerWhenTheSyncKeepsFailing() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        server.update { $0.broken = ["getPlaylists"] }
        for _ in 0..<3 { #expect(await model.sync(.automatic) == false) }
        let before = server.count("getPlaylists")
        model.lastSyncAttempt = Date(timeIntervalSinceNow: -AppModel.syncRetry - 1)
        await model.syncIfDue(after: AppModel.syncInterval)
        #expect(server.count("getPlaylists") == before)
        model.lastSyncAttempt = Date(timeIntervalSinceNow: -AppModel.syncRetry * 4 - 1)
        server.update { $0.broken = [] }
        await model.syncIfDue(after: AppModel.syncInterval)
        #expect(!model.lastSyncFailed)
        #expect(model.syncFailures == 0)
    }

    @Test func aNewAddressDoesNotWaitForAStuckRefresh() async throws {
        let old = try await FakeServer()
        let new = try await FakeServer()
        new.update { $0.albums = ["a1", "a2", "a3"] }
        let model = try await signedIn(old)
        old.update { $0.delays = ["getArtists": 30, "getAlbumList2": 30] }
        let before = old.count("getArtists")
        let refresh = Task { await model.library.refreshLibrary() }
        await eventually { old.count("getArtists") > before }
        try await model.updateAccount(remote: new.url, local: "", password: "")
        #expect(await eventually { model.library.albums.count == 3 && !model.isSyncing })
        #expect(!model.lastSyncFailed)
        _ = await refresh.value
    }

    @Test func theOldAccountLeavesNothingBehind() async throws {
        let old = try await FakeServer()
        let new = try await FakeServer()
        let model = try await signedIn(old)
        model.preferences.offlineMode = true
        model.library.report(song: Song(id: "a11", title: "Song"), submission: true)
        model.preferences.offlineMode = false
        old.update { $0.delays["ping"] = 1 }
        let before = old.count("ping")
        let check = Task { await model.refreshConnection() }
        await eventually { old.count("ping") > before }
        await model.signOut()
        try await model.signIn(remote: new.url, local: "", username: "listener", password: "one")
        await eventually { model.preferences.lastSync != nil }
        await check.value
        try await Task.sleep(for: .milliseconds(1100))
        #expect(model.activeURL?.absoluteString.hasPrefix(new.url) == true)
        #expect(model.isReachable)
        #expect(new.count("scrobble") == 0)
    }

    // MARK: A server that cannot convert music

    @Test func downloadsTheOriginalWhenTheServerCannotConvert() async throws {
        let server = try await FakeServer()
        // Without songs to try, the check after a sync cannot find out before the download does.
        server.update { $0.cannotConvert = true; $0.broken = ["getRandomSongs"] }
        let model = try await signedIn(server)
        model.preferences.downloadQuality = .high
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(model.downloads.failed.isEmpty)
        #expect(model.downloads.index.fileName(for: "a11")?.hasSuffix(".wav") == true)

        // The next album is not asked for twice.
        #expect(!model.serverConverts)
        let before = server.count("stream")
        await model.download(album: Album(id: "a2", name: "Album a2"))
        #expect(await eventually { model.downloads.index.count == 4 })
        #expect(server.count("stream") == before + 2)
    }

    @Test func asksTheServerWhetherItConverts() async throws {
        let server = try await FakeServer()
        server.update { $0.cannotConvert = true }
        let model = try await signedIn(server)
        #expect(await eventually { model.preferences.conversionChecked != nil })
        #expect(!model.serverConverts)

        // The answer holds for a day, unless the user asks for a sync.
        server.update { $0.cannotConvert = false }
        let before = server.count("getRandomSongs")
        await model.sync(.automatic)
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.count("getRandomSongs") == before)
        #expect(!model.serverConverts)
        await model.syncNow()
        #expect(await eventually { model.serverConverts })
    }

    @Test func aConnectionThatBreaksSaysNothingAboutConverting() async throws {
        let server = try await FakeServer()
        server.update { $0.broken = ["stream"] }
        let model = try await signedIn(server)
        #expect(await eventually { server.count("stream") > 0 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.preferences.serverConverts == nil)
        #expect(model.serverConverts)
    }

    // MARK: A server that refuses too many covers at once

    private func missingCovers(_ count: Int, from model: AppModel) async -> Int {
        await withTaskGroup(of: Bool.self) { group in
            for index in 0..<count {
                group.addTask { await model.artwork.artwork(id: "cover-x\(index)", size: .thumbnail) == nil }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
    }

    @Test func asksForAFewCoversAtATime() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let before = server.count("getCoverArt")
        server.update { $0.coverLimit = 4; $0.delays["getCoverArt"] = 0.03 }
        #expect(await missingCovers(60, from: model) == 0)
        #expect(server.count("getCoverArt") == before + 60)
    }

    @Test func asksAgainForACoverTheServerWasTooBusyFor() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        server.update { $0.coversToRefuse = 3 }
        #expect(await missingCovers(8, from: model) == 0)
    }
}
