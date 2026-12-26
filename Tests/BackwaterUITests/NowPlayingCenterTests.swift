import BackwaterKit
import MediaPlayer
import Testing
@testable import BackwaterUI

@MainActor
@Suite struct NowPlayingCenterTests: AppModelTesting {
    private func picture(side: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return try #require(context.makeImage())
    }

    @Test func theCarGetsTheLineAndThePictureWithTheLyrics() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let model = try await signedIn(server)
        let center = NowPlayingCenter(player: model.player)
        #expect(center.describe() == nil)
        await model.play(album: Album(id: "a1", name: "Album a1"))
        #expect(model.player.currentSong != nil)

        // Another size for every line, to tell the pictures apart.
        for side in [40, 50] {
            model.player.nowPlayingOverride = .init(subtitle: "Line \(side)", artwork: try picture(side: side))
            let artwork = try #require(center.describe()?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
            #expect(artwork.bounds.width == CGFloat(side))
            #expect(center.describe()?[MPMediaItemPropertyArtist] as? String == "Line \(side)")
            // CarPlay stops taking updates for a while when the title of a song keeps changing.
            #expect(center.describe()?[MPMediaItemPropertyTitle] as? String == model.player.currentSong?.title)
        }

        model.player.nowPlayingOverride = .init()
        let artwork = center.describe()?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        #expect(artwork?.bounds.width != 50)
        #expect(center.describe()?[MPMediaItemPropertyArtist] as? String == model.player.currentSong?.artist ?? "")
        model.player.stop()
    }
}
