import BackwaterGlance
import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI
@testable import BackwaterWatch

@MainActor
@Suite(.serialized) struct ServersTests: AppModelTesting {
    private func model(_ paths: AppPaths, _ secrets: any SecretStore, _ defaults: UserDefaults) -> AppModel {
        let model = AppModel(paths: paths, secrets: secrets, defaults: defaults, backgroundDownloads: false, listenBrainz: ListenBrainz(userAgent: "test"))
        model.player.isMuted = true
        return model
    }

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")! }

    @Test func eachServerKeepsItsOwnThings() async throws {
        let first = try await FakeServer(), second = try await FakeServer()
        defer { withExtendedLifetime((first, second)) {} }
        second.update { $0.albums = ["a1", "a2", "a3"]; $0.coverShade = 0.9 }
        let paths = AppPaths.temporary(), secrets = MemorySecretStore(), defaults = defaults()
        let model = model(paths, secrets, defaults)
        try await model.signIn(remote: first.url, local: "", username: "listener", password: "one")
        await eventually { model.preferences.lastSync != nil }
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        let songs = await model.songs(of: Album(id: "a2", name: "Album a2"))
        model.player.play(songs, startAt: 1)
        model.preferences.setLyricsOffset(1.5, for: songs[0])
        model.preferences.offlineMode = true
        model.library.report(song: songs[0], submission: true)
        model.preferences.offlineMode = false
        let home = try #require(model.profile)

        try await model.signIn(remote: second.url, local: "", username: "listener", password: "two")
        #expect(model.phase == .ready)
        #expect(model.servers.count == 2)
        #expect(model.otherServers == [home])
        #expect(model.player.queue.isEmpty)
        #expect(model.downloads.index.count == 0)
        #expect(model.preferences.lyricsOffset(for: songs[0]) == 0)
        #expect(await eventually { model.library.albums.count == 3 && !model.isSyncing })
        #expect(second.count("scrobble") == 0)
        let away = try #require(model.profile)
        await model.download(album: Album(id: "a2", name: "Album a2"))
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(model.downloads.index.contains("a21"))

        await model.use(home)
        #expect(model.profile == home)
        #expect(model.activeURL?.absoluteString.hasPrefix(first.url) == true)
        #expect(model.downloads.index.contains("a11") && !model.downloads.index.contains("a21"))
        #expect(model.downloads.localURL(for: Song(id: "a11", title: "Song")) != nil)
        #expect(model.player.currentSong?.id == "a22")
        #expect(!model.player.isPlaying)
        #expect(model.preferences.lyricsOffset(for: songs[0]) == 1.5)
        #expect(await eventually { model.library.albums.count == 2 && !model.isSyncing })
        #expect(await eventually { first.asked("scrobble").contains("a21") })

        // The next start opens the server that was used last, with the other one still there.
        await model.use(away)
        #expect(await eventually { model.preferences.lastSync != nil && !model.isSyncing })
        let later = self.model(paths, secrets, defaults)
        await later.start()
        #expect(later.profile == away)
        #expect(later.otherServers == [home])
        #expect(later.downloads.index.contains("a21"))

        // Signing out leads to the other server and leaves nothing behind.
        await later.signOut()
        #expect(later.phase == .ready)
        #expect(later.profile == home)
        #expect(later.servers == [home])
        #expect(later.downloads.index.contains("a11"))
        #expect(!FileManager.default.fileExists(atPath: paths.inside(away.folder).support.path))
        #expect(secrets.read(account: away.id.uuidString) == nil)
        await later.signOut()
        #expect(later.phase == .signedOut)
        #expect(later.servers.isEmpty)
        #expect(later.downloads.index.count == 0)
    }

    @Test func theSameServerIsNotAddedTwice() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        await #expect(throws: ServerFailure.alreadyThere) {
            try await model.signIn(remote: server.url, local: "", username: "listener", password: "one")
        }
        #expect(model.servers.count == 1)
        #expect(model.phase == .ready)
        // Another person on it is fine, and a server that does not answer changes nothing.
        await #expect(throws: (any Error).self) { try await model.signIn(remote: "http://127.0.0.1:9", local: "", username: "listener", password: "one") }
        #expect(model.phase == .ready)
        #expect(model.activeURL != nil)
        try await model.signIn(remote: server.url, local: "", username: "guest", password: "one")
        #expect(model.servers.count == 2)
    }

    @Test func aDownloadThatWasOnItsWayGoesOnLater() async throws {
        let first = try await FakeServer(), second = try await FakeServer()
        defer { withExtendedLifetime((first, second)) {} }
        let model = try await signedIn(first)
        let home = try #require(model.profile)
        first.update { $0.delays = ["stream": 5, "download": 5] }
        await model.download(album: Album(id: "a1", name: "Album a1"))
        try await model.signIn(remote: second.url, local: "", username: "listener", password: "one")
        #expect(model.downloads.activeCount == 0)
        first.update { $0.delays = [:] }
        await model.use(home)
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(model.downloads.failed.isEmpty)
    }

    // MARK: A gate in front of the server

    @Test func getsThroughAGate() async throws {
        let server = try await FakeServer()
        server.update { $0.gate = ("X-Gate", "open") }
        let model = model(.temporary(), MemorySecretStore(), defaults())
        await #expect(throws: SubsonicError.notSubsonic) {
            try await model.signIn(remote: server.url, local: "", username: "listener", password: "one")
        }
        #expect(model.phase != .ready)
        try await model.signIn(remote: server.url, local: "", username: "listener", password: "one", headers: [ServerHeader(name: "X-Gate", value: "open")])
        #expect(await eventually { model.preferences.lastSync != nil })
        #expect(model.library.albums.count == 2)

        // Covers, downloads and the music itself come through it too.
        #expect(await model.artwork.artwork(id: "cover-a1", size: .thumbnail) != nil)
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        await model.play(album: Album(id: "a2", name: "Album a2"))
        #expect(await eventually { model.player.isPlaying && !model.player.isBuffering })
        model.player.stop()

        // The gate has a new key.
        server.update { $0.gate = ("X-Gate", "changed") }
        await #expect(throws: (any Error).self) { try await model.updateAccount(remote: server.url, local: "", password: "", headers: [ServerHeader(name: "X-Gate", value: "wrong")]) }
        let profile = try #require(model.profile)
        #expect(model.headers(of: profile).map(\.value) == ["open"])
        try await model.updateAccount(remote: server.url, local: "", password: "", headers: [ServerHeader(name: "X-Gate", value: "changed")])
        #expect(await model.sync(.automatic))
    }

    @Test func aServerThatSendsUsElsewhereKeepsItsKeyToItself() async throws {
        let server = try await FakeServer(), other = try await FakeServer()
        defer { withExtendedLifetime((server, other)) {} }
        let model = model(.temporary(), MemorySecretStore(), defaults())
        try await model.signIn(remote: server.url, local: "", username: "listener", password: "one", headers: [ServerHeader(name: "X-Gate", value: "open")])
        #expect(await eventually { model.preferences.lastSync != nil })
        #expect(server.lastHeaders["x-gate"] == "open")
        server.update { $0.movedTo = other.url }
        #expect(await model.sync(.automatic))
        #expect(other.count("getArtists") > 0)
        #expect(other.lastHeaders["x-gate"] == nil)
        await model.play(album: Album(id: "a2", name: "Album a2"))
        #expect(await eventually { other.count("stream") + other.count("download") > 0 })
        #expect(other.lastHeaders["x-gate"] == nil)
        model.player.stop()
    }

    // MARK: The watch

    @Test func theWatchFollowsTheServerOfTheIPhone() async throws {
        let first = try await FakeServer(), second = try await FakeServer()
        defer { withExtendedLifetime((first, second)) {} }
        second.update { $0.gate = ("X-Gate", "open") }
        func account(_ server: FakeServer) throws -> WristAccount {
            WristAccount(id: UUID(), addresses: [URL(string: server.url)!], credentials: try JSONEncoder().encode(SubsonicCredentials(username: "listener", password: "secret")))
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "watch-\(UUID().uuidString)")
        let watch = WatchModel(folder: folder, secrets: MemorySecretStore(), backgroundIdentifier: nil)
        var home = try account(first), away = try account(second)
        away.folder = "servers/away"
        (away.headers, away.guarded) = (try JSONEncoder().encode([ServerHeader(name: "X-Gate", value: "open")]), URL(string: second.url))
        (home.folders, away.folders) = (["servers/away"], ["servers/away"])
        watch.send = { [home] _ in WristReply(state: WristState(isSignedIn: true), account: home) }
        await watch.opened()
        #expect(await watch.keep(.album(Album(id: "a1", name: "Album a1"))))
        #expect(await eventually { watch.music.missing.isEmpty && watch.music.index.count == 2 })

        watch.send = { [away] _ in WristReply(state: WristState(isSignedIn: true), account: away) }
        await watch.opened()
        #expect(watch.music.items.isEmpty)
        #expect(await watch.keep(.album(Album(id: "a2", name: "Album a2"))))
        #expect(await eventually { watch.music.missing.isEmpty && watch.music.index.contains("a21") })

        watch.send = { [home] _ in WristReply(state: WristState(isSignedIn: true), account: home) }
        await watch.opened()
        #expect(watch.music.index.contains("a11") && !watch.music.index.contains("a21"))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "servers/away").path))
        home.folders = []
        watch.send = { [home] _ in WristReply(state: WristState(isSignedIn: true), account: home) }
        await watch.opened()
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "servers/away").path))
        #expect(watch.music.index.count == 2)
    }
}
