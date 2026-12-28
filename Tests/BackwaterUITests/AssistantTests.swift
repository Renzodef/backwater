import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
@Suite(.serialized) struct AssistantTests: AppModelTesting {
    private func request(_ id: String, _ action: String, _ music: String, ago: TimeInterval = 5, device: String = "mac", more: String = "") -> String {
        #"{"id":"\#(id)","at":\#(Int(Date().timeIntervalSince1970 - ago)),"do":"\#(action)","music":["\#(music)"],"device":"\#(device)","from":"Harbor"\#(more)}"#
    }

    private func ask(_ server: FakeServer, _ requests: String...) {
        server.update { $0.bookmarkComments = [#"{"backwater":1,"requests":[\#(requests.joined(separator: ","))]}"#] }
    }

    /// The app also looks by itself, for example when the network is found, and two looks never run side by side.
    private func look(_ model: AppModel, isLooking: Bool = false) async {
        while model.isReadingRequests { try? await Task.sleep(for: .milliseconds(5)) }
        await model.readRequests(isLooking: isLooking)
    }

    @Test func playsWhatWasAskedForOnce() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        ask(server, request("r1", "play", "album:a1"))
        await look(model)
        #expect(model.player.queue.items.map(\.song.id) == ["a11", "a12"])
        #expect(model.player.intendsToPlay)
        #expect(await eventually { server.savedClient.hasPrefix("Backwater Mac") })

        model.player.next()
        await look(model)
        #expect(model.player.currentSong?.id == "a12")
        ask(server, request("r1", "play", "album:a1"), request("r2", "play", "song:a21", more: #","when":"last""#), request("r3", "play", "album:a2", device: "iphone"))
        await look(model)
        #expect(model.player.queue.items.map(\.song.id) == ["a11", "a12", "a21"])
        #expect(model.player.currentSong?.id == "a12")
        #expect(model.preferences.handledRequests == ["r1", "r2", "r3"])
        ask(server, request("r3", "play", "album:a2", device: "iphone"))
        await look(model)
        #expect(model.preferences.handledRequests == ["r3"])
    }

    @Test func aSleepingAppPlaysOnlyWhenItIsCalled() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        model.appEnteredBackground()
        ask(server, request("r1", "play", "album:a1"))
        await look(model, isLooking: true)
        #expect(!model.player.intendsToPlay)
        try await model.carryOutRequests()
        #expect(model.player.intendsToPlay)
        #expect(model.player.queue.items.map(\.song.id) == ["a11", "a12"])
        // Nothing new is waiting, and that is no failure.
        try await model.carryOutRequests()
        #expect(model.player.currentSong?.id == "a11")
    }

    @Test func offersOlderMusicInsteadOfStartingIt() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        ask(server, request("r1", "play", "album:a2", ago: 3_600))
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        await look(model)
        let offer = try #require(model.queueElsewhere)
        #expect(!model.player.intendsToPlay)
        #expect(offer.place == "Harbor")
        #expect(offer.symbol == "sparkles")
        // What another device was playing is not more important than what was asked for.
        server.update { $0.savedQueue = (["a11"], "a11", 0, "Backwater iPhone 0000") }
        await model.lookForQueueElsewhere()
        #expect(model.queueElsewhere == offer)
        model.continueFromElsewhere()
        #expect(model.queueElsewhere == nil)
        #expect(await eventually { model.player.isPlaying })
        #expect(model.player.currentSong?.id == "a21")
    }

    @Test func downloadsAndDoesNotBringBackWhatWasRemoved() async throws {
        let server = try await FakeServer()
        ask(server, request("r1", "download", "album:a1", ago: 90_000))
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        await look(model)
        #expect(await eventually { model.downloads.isDownloaded(album: Album(id: "a1", name: "Album a1", songCount: 2)) })
        model.downloads.remove(album: Album(id: "a1", name: "Album a1"))
        await look(model)
        #expect(model.downloads.index.count == 0)
        #expect(model.downloads.activeCount == 0)
        // Asked for once more, it comes again.
        ask(server, request("r2", "download", "song:a12"), request("r3", "download", "artist:ar1"))
        await look(model)
        #expect(await eventually { model.downloads.index.count == 4 })
    }

    @Test func triesAgainWhenTheServerWentAway() async throws {
        let server = try await FakeServer()
        ask(server, request("r1", "download", "song:a21"))
        server.update { $0.broken = ["getSong"] }
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        await look(model)
        #expect(model.preferences.handledRequests.isEmpty)
        server.update { $0.broken = [] }
        await look(model)
        #expect(model.preferences.handledRequests == ["r1"])
        #expect(await eventually { model.downloads.index.contains("a21") })
    }

    @Test func looksSeldomWhereNoAssistantIsUsed() async throws {
        let server = try await FakeServer()
        server.update { $0.bookmarkComments = ["Where I stopped"] }
        let model = try await signedIn(server)
        #expect(await eventually { server.count("getBookmarks") == 1 && !model.isReadingRequests })
        await look(model)
        #expect(server.count("getBookmarks") == 1)
        ask(server)
        await look(model, isLooking: true)
        #expect(model.hasAssistant)
        await look(model)
        #expect(server.count("getBookmarks") == 3)
    }

    @Test func showsChangesOfPlaylists() async throws {
        let server = try await FakeServer()
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isSyncing && !model.isReadingRequests })
        let before = server.count("getPlaylists")
        ask(server, #"{"id":"r1","at":\#(Int(Date().timeIntervalSince1970)),"do":"refresh"}"#)
        await look(model)
        #expect(server.count("getPlaylists") == before + 1)
    }
}
