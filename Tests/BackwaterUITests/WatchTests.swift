import BackwaterGlance
import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI
@testable import BackwaterWatch

@MainActor
@Suite(.serialized) struct WatchTests: AppModelTesting {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "watch-\(UUID().uuidString)")

    private func account(_ server: FakeServer, id: UUID = UUID(), username: String = "listener") throws -> WristAccount {
        WristAccount(id: id, addresses: [URL(string: "http://127.0.0.1:9")!, URL(string: server.url)!],
                     credentials: try JSONEncoder().encode(SubsonicCredentials(username: username, password: "secret")))
    }

    /// A watch next to an iPhone where this account is signed in.
    private func watch(_ account: WristAccount?, secrets: any SecretStore = MemorySecretStore()) async -> WatchModel {
        let model = WatchModel(folder: folder, secrets: secrets, backgroundIdentifier: nil)
        model.send = { _ in WristReply(state: WristState(isSignedIn: account != nil), account: account) }
        await model.opened()
        return model
    }

    private let album = WatchItem.album(Album(id: "a1", name: "Album a1"))

    @Test func keepsAnAlbumAndPlaysItWithoutTheServer() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let secrets = MemorySecretStore()
        let model = await watch(try account(server), secrets: secrets)
        await model.loadChoices()
        #expect(model.albums.map(\.title) == ["Album a1", "Album a2"])
        #expect(await model.keep(album))
        #expect(await eventually { model.music.missing.isEmpty })
        #expect(model.music.progress(of: album) == (2, 2))
        await model.music.saved()

        // Another day, far from everything.
        server.update { $0.isDown = true }
        let later = WatchModel(folder: folder, secrets: secrets, backgroundIdentifier: nil)
        await later.opened()
        #expect(later.account != nil)
        let songs = later.music.songs(of: album)
        #expect(songs.map(\.id) == ["a11", "a12"])
        later.player.play(songs)
        #expect(await eventually { later.player.isPlaying })
        #expect(await eventually { later.player.current?.id == "a12" })
        #expect(await eventually { !later.player.isPlaying && later.player.time == 0 })
        later.player.stop()
    }

    @Test func finishesADownloadThatWasInterrupted() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let secrets = MemorySecretStore()
        let account = try account(server)
        let model = await watch(account, secrets: secrets)
        server.update { $0.broken = ["stream"] }
        #expect(await model.keep(album))
        #expect(model.music.progress(of: album) == (0, 2))
        await model.music.saved()
        try await Task.sleep(for: .milliseconds(300))
        server.update { $0.broken = [] }
        let later = await watch(account, secrets: secrets)
        #expect(await eventually { later.music.progress(of: album) == (2, 2) })
    }

    @Test func saysWhenAnAlbumDoesNotFit() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let model = await watch(try account(server))
        await model.loadChoices()
        let music = model.music
        let songs = (0..<3).map { Song(id: "s\($0)", title: "Song \($0)", albumId: "a1", suffix: "wav", size: 20_000_000) }
        music.room = { [unowned music] _ in 50_000_000 - Int64(music.index.count) * 20_000_000 }
        #expect(music.shortage(for: songs) == SpaceShortage(needed: 60_000_000, room: 50_000_000))
        #expect(music.shortage(for: Array(songs.prefix(2))) == nil)
        music.keep(album, songs: songs)
        #expect(music.running == ["s0", "s1"])
        #expect(music.isFull)
        #expect(await eventually { music.index.count == 2 })
        #expect(music.missing.map(\.id) == ["s2"])
        #expect(music.isFull)
        music.room = { _ in 90_000_000 }
        music.tryAgain()
        #expect(await eventually { music.missing.isEmpty })
        #expect(!music.isFull)
    }

    @Test func asksForAFewSongsAtATime() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let model = await watch(try account(server))
        await model.loadChoices()
        let songs = (0..<30).map { Song(id: "s\($0)", title: "Song \($0)", albumId: "a1", suffix: "wav") }
        model.music.keep(album, songs: songs)
        #expect(model.music.running.count == WatchMusic.aheadLimit)
        // The first few begin at once, the others one after another. Only the system keeps to that, and not in a test.
        let spread = Double(WatchMusic.aheadLimit - WatchMusic.limit) * songs[0].downloadPace
        #expect(abs(model.music.lastBegin.timeIntervalSinceNow - spread) < 5)
        #expect(await eventually { model.music.missing.isEmpty })
    }

    @Test func removingMusicFreesItsSpaceButNotWhatAnotherListNeeds() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        server.update { $0.starredSongs = ["a11"] }
        let model = await watch(try account(server))
        await model.loadChoices()
        let favorites = try #require(model.playlists.first)
        #expect(favorites.isFavorites)
        #expect(await model.keep(album))
        #expect(await model.keep(favorites))
        #expect(await eventually { model.music.missing.isEmpty })
        model.remove(album)
        #expect(model.music.index.count == 1)
        #expect(model.music.songs(of: favorites).map(\.id) == ["a11"])
        let files = folder.appending(path: "music/files")
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.path).count == 1)

        // The heart went away on the iPhone, so the song goes too.
        server.update { $0.starredSongs = ["a22"] }
        #expect(await model.keep(favorites))
        #expect(await eventually { model.music.songs(of: favorites).map(\.id) == ["a22"] })
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.path).count == 1)
    }

    @Test func onlySigningOutEmptiesTheWatch() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let account = try account(server)
        let model = await watch(account)
        #expect(await model.keep(album))
        #expect(await eventually { model.music.missing.isEmpty })

        // An iPhone that was just restarted cannot tell yet who is signed in.
        await model.take(WristState(isSignedIn: false))
        #expect(model.music.index.count == 2)
        // Signed out of something else, long ago.
        await model.take(WristState(isSignedIn: true, signedOut: UUID()))
        #expect(model.music.index.count == 2)
        // The same person signed in once more.
        let again = try self.account(server)
        model.send = { _ in WristReply(state: WristState(isSignedIn: true), account: again) }
        await model.greet()
        #expect(model.account == again)
        #expect(model.music.index.count == 2)

        await model.take(WristState(isSignedIn: false, signedOut: again.id))
        #expect(model.account == nil)
        #expect(model.music.index.count == 0)
        #expect(model.music.items.isEmpty)
    }

    @Test func countsWhatWasPlayed() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let secrets = MemorySecretStore()
        let account = try account(server)
        let model = await watch(account, secrets: secrets)
        #expect(await model.keep(album))
        #expect(await eventually { model.music.missing.isEmpty })
        await model.music.saved()
        model.player.play(model.music.songs(of: album))
        #expect(await eventually { server.asked("scrobble") == ["a11", "a12"] })
        #expect(server.asked("scrobble", "submission") == ["true", "true"])

        // Without the server the plays wait, also when the app is closed in between.
        server.update { $0.isDown = true }
        let asked = server.count("scrobble")
        model.player.play(model.music.songs(of: album), startAt: 1)
        try await Task.sleep(for: .seconds(2.6))
        let later = WatchModel(folder: folder, secrets: secrets, backgroundIdentifier: nil)
        await later.start()
        server.update { $0.isDown = false }
        await later.opened()
        #expect(await eventually { server.count("scrobble") > asked && server.asked("scrobble").last == "a12" })

        // A song that was only touched does not count.
        let before = server.count("scrobble")
        later.player.play(later.music.songs(of: album))
        #expect(await eventually { later.player.isPlaying })
        later.player.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.count("scrobble") == before)
    }

    @Test func countsNothingWhenThePlayHistoryIsOff() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        var account = try account(server)
        account.countsPlays = false
        let model = await watch(account)
        #expect(await model.keep(album))
        #expect(await eventually { model.music.missing.isEmpty })
        model.player.play(model.music.songs(of: album), startAt: 1)
        try await Task.sleep(for: .seconds(2.6))
        #expect(server.count("scrobble") == 0)
    }
}
