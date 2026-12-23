import AVFoundation
import BackwaterKit
import MediaPlayer
import Testing
@testable import BackwaterUI

@MainActor
@Suite struct LockScreenTests: AppModelTesting {
    private func cover(red: CGFloat = 0.8, green: CGFloat = 0.1, blue: CGFloat = 0.1) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        return try #require(context.makeImage())
    }

    /// The color in the middle of a picture.
    private func middle(of image: CGImage) throws -> SIMD3<Double> {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(try #require(image.cropping(to: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1))),
                     in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2])) / 255
    }

    @Test(arguments: LockScreenCover.Shape.allCases)
    func theFilmShowsTheCover(shape: LockScreenCover.Shape) async throws {
        let cover = try cover()
        var film: StillFilm? = StillFilm { LockScreenCover.picture(cover: cover, palette: .neutral, shape: shape) }
        let picture = try #require(film?.picture)
        #expect(CGSize(width: picture.width, height: picture.height) == shape.size)

        let url = try #require(await film?.file())
        #expect(await film?.file() == url)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.isPlayable))
        #expect(try await asset.load(.duration).seconds == 4)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == shape.size)
        for second in [0.0, 3.5] {
            let frame = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(seconds: second, preferredTimescale: 600)).image
            let difference = try middle(of: frame) - middle(of: picture)
            #expect(abs(difference.x) < 0.06 && abs(difference.y) < 0.06 && abs(difference.z) < 0.06)
        }

        film = nil
        #expect(await eventually { !FileManager.default.fileExists(atPath: url.path) })
    }

    @Test func aSongWithoutACoverStillHasAPicture() {
        for shape in LockScreenCover.Shape.allCases {
            #expect(LockScreenCover.picture(cover: nil, palette: .neutral, shape: shape) != nil)
        }
    }

    @Test func theLockScreenKeepsTheCoverWhileTheCarShowsLyrics() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let center = NowPlayingCenter(player: model.player)
        #expect(center.describe() == nil)
        await model.play(album: Album(id: "a1", name: "Album a1"))
        #expect(model.player.currentSong != nil)
        let keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        func animated() -> [MPMediaItemAnimatedArtwork] {
            let info = center.describe() ?? [:]
            return keys.compactMap { info[$0] as? MPMediaItemAnimatedArtwork }
        }
        #expect(animated().isEmpty)

        model.player.nowPlayingArtworkOverride = try cover()
        let first = animated()
        #expect(first.count == keys.count)
        // The next line changes the picture in the car and leaves the lock screen alone.
        model.player.nowPlayingArtworkOverride = try cover(red: 0.1, green: 0.8)
        #expect(zip(first, animated()).allSatisfy { $0 === $1 })

        model.player.nowPlayingArtworkOverride = nil
        #expect(animated().isEmpty)
        model.player.stop()
    }
}
