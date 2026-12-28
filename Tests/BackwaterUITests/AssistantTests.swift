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

    /// What the server in the folder `mcp` leaves when it sends notifications through Apple.
    private func wantPush(_ server: FakeServer, _ style: String?, _ requests: String...) {
        let push = style.map { #","push":"\#($0)""# } ?? ""
        server.update { $0.randomSongs = ["a11", "a12"] }
        server.update { $0.bookmarkComments = [#"{"backwater":1\#(push),"requests":[\#(requests.joined(separator: ","))]}"#] }
    }

    @Test func givesItsAddressOnlyToAServerThatSendsNotifications() async throws {
        let server = try await FakeServer()
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        var asked = (token: 0, alerts: 0)
        model.push = PushAccess(environment: .production, register: { asked.token += 1 }, askForAlerts: { asked.alerts += 1 })
        await look(model, isLooking: true)
        #expect(asked == (0, 0))

        wantPush(server, "silent")
        await look(model, isLooking: true)
        #expect(asked == (1, 0))
        #expect(server.savedBookmarks.isEmpty)
        model.pushTokenArrived(Data(repeating: 0xAB, count: 32))
        #expect(await eventually { !server.savedBookmarks.isEmpty })
        let token = String(repeating: "ab", count: 32)
        // The song with the box keeps its bookmark.
        #expect(server.savedBookmarks == ["a12": #"{"backwater-push":1,"device":"mac","environment":"production","tag":"\#(model.preferences.deviceTag)","token":"\#(token)"}"#])
        #expect(asked == (1, 0))

        // Nothing is written again until there is another token, which takes the same place.
        wantPush(server, "alert")
        await look(model, isLooking: true)
        #expect(server.count("createBookmark") == 1)
        #expect(asked == (1, 1))
        model.pushTokenArrived(Data(repeating: 0xCD, count: 32))
        #expect(await eventually { server.savedBookmarks["a12"]?.contains("cdcd") == true })
        #expect(server.savedBookmarks.count == 1)

        await model.signOut()
        #expect(server.savedBookmarks.isEmpty)
    }

    @Test func leavesItsAddressLaterWhenAGateIsInTheWay() async throws {
        let server = try await FakeServer()
        wantPush(server, "silent")
        server.update { $0.broken = ["createBookmark"] }
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        model.push = PushAccess(environment: .development, token: Data(repeating: 1, count: 32), register: {}, askForAlerts: {})
        await look(model, isLooking: true)
        #expect(server.savedBookmarks.isEmpty)
        // The quick looks in between do not try each time.
        let before = server.count("createBookmark")
        await look(model)
        #expect(server.count("createBookmark") == before)
        server.update { $0.broken = [] }
        await look(model, isLooking: true)
        #expect(server.savedBookmarks.count == 1)
    }

    @Test func aNotificationStartsTheMusic() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        model.appEnteredBackground()
        ask(server, request("r1", "play", "album:a1"))
        #expect(await model.answerPush())
        #expect(model.player.isPlaying)
        #expect(model.player.currentSong?.id == "a11")
    }

    @Test func musicThatMayNotStartYetWaitsUntilTheAppIsOpened() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        let mayStart = model.player.hooks.mayStart
        model.player.hooks.mayStart = { false }
        model.appEnteredBackground()
        ask(server, request("r1", "play", "album:a1"), request("r2", "download", "song:a21"))
        #expect(await model.answerPush())
        // Nothing says that it plays, neither here nor on the server, and the download is not held up.
        #expect(!model.player.intendsToPlay)
        #expect(model.player.queue.isEmpty)
        #expect(server.savedClient.isEmpty)
        #expect(model.preferences.handledRequests == ["r2"])
        #expect(await eventually { model.downloads.index.contains("a21") })

        model.player.hooks.mayStart = mayStart
        model.appBecameActive()
        #expect(await eventually { model.player.isPlaying })
        #expect(model.player.currentSong?.id == "a11")
        #expect(await eventually { model.preferences.handledRequests == ["r1", "r2"] })
    }

    @Test func anAutomationStartsWhatTheNotificationMayNot() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        model.appEnteredBackground()
        ask(server, request("r1", "play", "album:a1"))
        // Both come at the same time. The system lets only the automation begin with music.
        var answers = [false, true]
        model.player.hooks.mayStart = { answers.isEmpty || answers.removeFirst() }
        async let woken = model.answerPush()
        try await model.carryOutRequests()
        #expect(await woken)
        #expect(await eventually { model.player.isPlaying })
        #expect(answers.isEmpty)
        #expect(model.player.queue.items.count == 2)
        #expect(model.preferences.handledRequests == ["r1"])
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

    private func command(_ id: String, _ action: String, ago: TimeInterval = 5) -> String {
        #"{"id":"\#(id)","at":\#(Int(Date().timeIntervalSince1970 - ago)),"do":"\#(action)","device":"mac","from":"Harbor"}"#
    }

    /// What the device said about a request, as the server in the folder `mcp` finds it.
    private func answer(_ id: String, on server: FakeServer) throws -> AssistantAnswer? {
        struct Note: Decodable { var done: [AssistantAnswer] }
        let notes = server.savedBookmarks.values.filter { $0.hasPrefix(#"{"backwater-done""#) }
        #expect(notes.count <= 1)
        return try notes.first.flatMap { try JSONDecoder().decode(Note.self, from: Data($0.utf8)).done.first { $0.id == id } }
    }

    /// A model that plays the two songs of an album, on a server where an assistant was.
    private func playing(_ server: FakeServer) async throws -> AppModel {
        server.update { $0.songSeconds = 30; $0.randomSongs = ["a11", "a12", "a21"] }
        ask(server)
        let model = try await signedIn(server)
        #expect(await eventually { model.hasAssistant && !model.isReadingRequests })
        ask(server, request("r0", "play", "album:a1"))
        await look(model)
        #expect(await eventually { model.player.isPlaying && server.savedClient.hasPrefix("Backwater Mac") })
        return model
    }

    @Test func anAssistantPausesSkipsAndGoesOn() async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        ask(server, command("r1", "pause"))
        await look(model)
        #expect(!model.player.intendsToPlay)
        #expect(try answer("r1", on: server) == AssistantAnswer(id: "r1", state: .paused, song: "a11"))
        // The song with the requests keeps its bookmark.
        #expect(server.savedBookmarks["a11"] == nil)

        ask(server, command("r2", "resume"))
        await look(model)
        #expect(model.player.isPlaying)
        #expect(try answer("r2", on: server) == AssistantAnswer(id: "r2", state: .playing, song: "a11"))

        ask(server, command("r3", "next"), command("r4", "next"))
        await look(model)
        #expect(model.player.currentSong?.id == "a12")
        #expect(try answer("r3", on: server) == AssistantAnswer(id: "r3", state: .playing, song: "a12"))
        #expect(try answer("r4", on: server) == AssistantAnswer(id: "r4", state: .playing, song: "a12", remark: .last))

        // The song before is meant, also when this one has played for a while.
        model.player.seek(to: 10)
        ask(server, command("r5", "previous"), command("r6", "previous"))
        await look(model)
        #expect(model.player.currentSong?.id == "a11")
        #expect(try answer("r5", on: server) == AssistantAnswer(id: "r5", state: .playing, song: "a11"))
        #expect(try answer("r6", on: server) == AssistantAnswer(id: "r6", state: .playing, song: "a11", remark: .first))
        #expect(server.savedBookmarks.count == 1)

        await model.signOut()
        #expect(server.savedBookmarks.isEmpty)
    }

    @Test(arguments: ["stop", "close"]) func anAssistantEndsTheMusic(_ action: String) async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        model.appEnteredBackground()
        ask(server, request("r1", "play", "album:a2"), command("r2", action))
        #expect(await model.answerPush())
        #expect(model.player.queue.isEmpty)
        #expect(!model.player.isPlaying && !model.player.intendsToPlay)
        #expect(try answer("r2", on: server) == AssistantAnswer(id: "r2", state: action == "stop" ? .stopped : .closed))
        #expect(model.closings == (action == "stop" ? 0 : 1))
        // Nothing is left to go on with, here or on another device, and the music that was asked for before stays away.
        #expect(server.savedClient.isEmpty)
        #expect(model.queueElsewhere == nil)
        #expect(model.preferences.handledRequests == ["r1", "r2"])

        ask(server, command("r3", "resume"), command("r4", "pause"), command("r5", "next"))
        #expect(await model.answerPush())
        for id in ["r3", "r4", "r5"] { #expect(try answer(id, on: server) == AssistantAnswer(id: id, state: .stopped, remark: .empty)) }
        ask(server, request("r6", "play", "album:a2"))
        #expect(await model.answerPush())
        #expect(model.player.isPlaying)
        #expect(model.player.currentSong?.id == "a21")
    }

    @Test func closingSaysWhatIsLeft() async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        ask(server, command("r1", "close"))
        await look(model)
        #expect(try answer("r1", on: server)?.remark == .visible)

        // Where the app may quit, it does so after everything is written down, or it would quit again at the next start.
        var handled: Set<String>?
        model.quit = { handled = model.preferences.handledRequests }
        ask(server, command("r2", "close"))
        await look(model)
        #expect(try answer("r2", on: server)?.remark == .quits)
        #expect(handled == ["r2"])
        await look(model)
        #expect(server.count("deleteBookmark") == 0)
    }

    @Test func aDownloadKeepsTheAppFromQuitting() async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        var quits = 0
        model.quit = { quits += 1 }
        server.update { $0.delays = ["stream": 1.5, "download": 1.5] }
        ask(server, request("r1", "download", "song:a21"), command("r2", "close"))
        await look(model)
        #expect(model.downloads.activeCount == 1)
        #expect(quits == 0)
        #expect(model.closings == 1)
        #expect(try answer("r2", on: server)?.remark == .visible)
        #expect(await eventually { model.downloads.index.contains("a21") })
    }

    @Test func stoppingLeavesTheQueueOfAnotherDevice() async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        server.update { $0.savedQueue = (["a21"], "a21", 0, "Backwater iPhone 0000") }
        ask(server, command("r1", "stop"))
        await look(model)
        #expect(server.savedClient == "Backwater iPhone 0000")
    }

    @Test func aLateCommandIsForgotten() async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        ask(server, command("r1", "stop", ago: 300))
        await look(model)
        #expect(model.player.isPlaying)
        #expect(try answer("r1", on: server) == nil)
        #expect(model.preferences.handledRequests == ["r1"])
    }

    @Test func goingOnWaitsUntilTheSystemAllowsIt() async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        model.player.pause()
        #expect(await eventually { !model.player.isPlaying })
        let mayStart = model.player.hooks.mayStart
        model.player.hooks.mayStart = { false }
        model.appEnteredBackground()
        ask(server, command("r1", "resume"))
        #expect(await model.answerPush())
        // Nobody hears anything, so nobody says so.
        #expect(!model.player.intendsToPlay)
        #expect(try answer("r1", on: server) == nil)
        model.player.hooks.mayStart = mayStart
        #expect(await model.answerPush())
        #expect(model.player.isPlaying)
        #expect(try answer("r1", on: server)?.state == .playing)
    }

    @Test func aBrokenConnectionIsNoAnswer() async throws {
        let server = try await FakeServer()
        let model = try await playing(server)
        server.update { $0.broken = ["createBookmark"] }
        ask(server, command("r1", "pause"))
        await look(model)
        #expect(!model.player.intendsToPlay)
        #expect(server.savedBookmarks.isEmpty)
        #expect(model.preferences.handledRequests == ["r1"])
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
