import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

/// What Siri and Shortcuts can do.
@MainActor
@Suite(.serialized) struct NamedMusicTests: AppModelTesting {
    @Test func referencesSurviveBeingHandedToTheSystem() {
        for reference in [MusicReference.song("s:1"), .album("a"), .artist("b"), .playlist("c"), .favorites] {
            #expect(MusicReference(reference.description) == reference)
        }
        #expect(MusicReference("album:") == nil)
        #expect(MusicReference("mood:calm") == nil)
    }

    @Test func findsMusicAndPlaysIt() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        let model = try await signedIn(server)
        let found = await model.music(matching: "Album a2")
        #expect(found.first?.reference == .album("a2"))
        #expect(await model.music([.album("a1"), .album("gone"), .song("a21")]).map(\.reference) == [.album("a1"), .song("a21")])
        #expect(await model.suggestedMusic().first?.reference == .favorites)
        try await model.play(.album("a1"), shuffled: false, place: nil)
        try await model.play(.song("a21"), shuffled: false, place: .next)
        #expect(model.player.queue.items.map(\.song.id) == ["a11", "a21", "a12"])
        await #expect(throws: MusicActionError.self) { try await model.play(.album("gone"), shuffled: false, place: nil) }
    }

    @Test func downloadsAndChangesPlaylists() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        try await model.startDownload(.album("a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        try await model.createPlaylist(named: "Harbor", with: [.album("a2")])
        #expect(server.count("createPlaylist") == 1)
        try await model.add([.song("a11")], to: .favorites)
        #expect(await eventually { server.asked("star").contains("a11") })
        await #expect(throws: MusicActionError.self) { try await model.add([.song("a11")], to: .album("a1")) }

        model.downloads.room = { _ in 30_000_000 }
        await #expect(throws: MusicActionError.self) { try await model.startDownload(.album("a2")) }
        #expect(model.downloads.arriving.isEmpty)
        #expect(model.spaceQuestion == nil)

        // The reason goes to whoever asked, and not to a screen that may not be open.
        model.preferences.offlineMode = true
        await #expect(throws: MusicActionError.self) { try await model.startDownload(.album("a2")) }
        await #expect(throws: MusicActionError.self) { try await model.createPlaylist(named: "Harbor", with: []) }
        #expect(model.library.notice == nil)
    }

    @Test func saysThatNobodyIsSignedIn() async {
        let model = AppModel(paths: .temporary(), secrets: MemorySecretStore(), defaults: UserDefaults(suiteName: "backwater.test.\(UUID().uuidString)")!,
                             backgroundDownloads: false, listenBrainz: ListenBrainz(userAgent: "test"))
        await #expect(throws: MusicActionError.self) { try await model.play(.album("a1"), shuffled: false, place: nil) }
        #expect(await model.suggestedMusic().isEmpty)
        #expect(MusicActionError.signedOut.errorDescription?.isEmpty == false)
    }
}
