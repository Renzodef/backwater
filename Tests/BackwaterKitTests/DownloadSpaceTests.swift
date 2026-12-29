@testable import BackwaterKit
import Foundation
import Testing

@Suite struct DownloadSpaceTests {
    @Test func tellsHowMuchIsMissing() throws {
        let shortage = try #require(SpaceShortage(needed: 900, room: 200))
        #expect(shortage.available == 200)
        #expect(shortage.missing == 700)
        #expect(SpaceShortage(needed: 900, room: -50)?.available == 0)
        #expect(SpaceShortage(needed: 900, room: 900) == nil)
        #expect(SpaceShortage(needed: 900, room: 1000, line: 100) == nil)
        #expect(SpaceShortage(needed: 900, room: 1000, line: 400)?.available == 600)
        // The device is not full, but nothing is left for this one.
        #expect(SpaceShortage(needed: 900, room: 1000, line: 5000)?.isTaken == true)
        #expect(SpaceShortage(needed: 900, room: -50)?.isTaken == false)
        #expect(SpaceShortage(needed: 900, room: nil) == nil)
    }

    @Test func knowsTheSizeOfASongBeforeItIsHere() throws {
        let client = SubsonicClient(baseURL: try #require(URL(string: "https://music.example.org")),
                                    credentials: SubsonicCredentials(username: "listener", password: "secret"))
        let flac = Song(id: "a", title: "", duration: 200, bitRate: 1000, suffix: "flac", size: 25_000_000)
        #expect(client.storedSize(of: flac, quality: .original) == 25_000_000)
        #expect(client.storedSize(of: flac, quality: .high) == 8_000_000)
        #expect(client.storedSize(of: flac, quality: .low) == 3_200_000)
        // Small enough already, so it comes as it is.
        let mp3 = Song(id: "b", title: "", duration: 200, bitRate: 128, suffix: "mp3", size: 3_300_000)
        #expect(client.storedSize(of: mp3, quality: .high) == 3_300_000)
        // This one cannot be played as it is.
        #expect(client.storedSize(of: Song(id: "c", title: "", duration: 100, suffix: "opus", size: 1_000_000), quality: .original) == 4_000_000)
        #expect(client.storedSize(of: Song(id: "d", title: ""), quality: .original) == 20_000_000)
    }

    @Test func thisDeviceHasRoom() throws {
        let room = try #require(DeviceSpace.room(for: 1))
        #expect(SpaceShortage(needed: .max, room: DeviceSpace.room(for: .max)) != nil)
        #expect(room > 0)
    }

    @Test func recognizesAFullDevice() {
        #expect(DeviceSpace.isFull(URLError(.cannotWriteToFile)))
        #expect(DeviceSpace.isFull(CocoaError(.fileWriteOutOfSpace)))
        #expect(DeviceSpace.isFull(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])))
        #expect(!DeviceSpace.isFull(URLError(.networkConnectionLost)))
    }
}
