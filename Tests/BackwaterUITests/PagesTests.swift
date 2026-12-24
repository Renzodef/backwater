import BackwaterKit
import SwiftUI
import Testing
@testable import BackwaterUI

@MainActor
@Suite struct PagesFromThePlayerTests {
    private let song = Song(id: "s", title: "Song", album: "Album", albumId: "a", artist: "Artist", artistId: "r")

    @Test func theNamesLeadToTheirPages() throws {
        let router = Router()
        router.isNowPlayingPresented = true
        router.open(try #require(song.artistRoute))
        #expect(!router.isNowPlayingPresented)
        router.isNowPlayingPresented = true
        router.open(try #require(song.albumRoute))
        #expect(router.path.map(\.name) == ["Artist", "Album"])
        #expect(Song(id: "s", title: "Song").albumRoute == nil)
        #expect(Song(id: "s", title: "Song").artistRoute == nil)
    }

    @Test func thePageBehindThePlayerIsNotOpenedTwice() throws {
        let router = Router()
        // The page came from the library, which knows more about the album than the song does.
        router.open(.album(Album(id: "a", name: "Album", songCount: 9, year: 1999)))
        router.isNowPlayingPresented = true
        router.open(try #require(song.albumRoute))
        #expect(!router.isNowPlayingPresented)
        #expect(router.path.count == 1)
        router.open(try #require(song.artistRoute))
        router.open(try #require(song.albumRoute))
        #expect(router.path.count == 3)
    }
}

private extension Route {
    var name: String {
        switch self {
        case .album(let album): album.name
        case .artist(let artist): artist.name
        case .playlist(let playlist): playlist.name
        case .shelf: ""
        }
    }
}

@Suite struct PictureZoomTests {
    private let window = CGSize(width: 400, height: 800)
    private let square = CGSize(width: 1000, height: 1000)

    @Test func staysBetweenTheWholePictureAndTheClosestView() {
        let zoom = PictureZoom()
        #expect(zoom.scaled(by: 0.2, around: .center, picture: square, window: window) == PictureZoom())
        #expect(zoom.scaled(by: 9, around: .center, picture: square, window: window).scale == PictureZoom.closest)
    }

    @Test func keepsThePointUnderTheFingers() {
        // Three quarters of the window width, 100 points right of the middle.
        let zoom = PictureZoom().scaled(by: 2, around: UnitPoint(x: 0.75, y: 0.5), picture: square, window: window)
        #expect(zoom.offset == CGSize(width: -100, height: 0))
    }

    @Test func neverLeavesTheWindow() {
        let near = PictureZoom(scale: 2).moved(by: CGSize(width: 900, height: 900), picture: square, window: window)
        // Twice as wide as the window, and exactly as high as it, so it only moves sideways.
        #expect(near.offset == CGSize(width: 200, height: 0))
        #expect(PictureZoom().moved(by: CGSize(width: 50, height: 50), picture: square, window: window) == PictureZoom())
        #expect(near.scaled(by: 0.5, around: .center, picture: square, window: window) == PictureZoom())
    }
}
