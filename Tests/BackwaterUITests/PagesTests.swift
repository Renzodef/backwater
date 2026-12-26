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
        router.open(.playlist(Playlist(id: "p", name: "Playlist", songCount: 9)))
        router.open(.playlist(Playlist(id: "p", name: "Renamed", songCount: 10)))
        #expect(router.path.count == 4)
    }

    @Test func thePlayerNamesThePlaylistOfTheSong() throws {
        let model = AppModel.preview(playing: false)
        let playlist = Playlist(id: "p", name: "Night drive"), other = Song(id: "o", title: "Other")
        model.library.playlists = [playlist]
        #expect(model.playingPlaylist == nil)
        model.play(songs: [song, Song(id: "t", title: "Third")], from: playlist)
        #expect(model.playingPlaylist?.name == "Night drive")
        // A new name shows at once.
        model.library.playlists = [Playlist(id: "p", name: "Morning drive")]
        #expect(model.playingPlaylist?.name == "Morning drive")
        // A song from somewhere else is not part of it, and the next one is again.
        model.enqueue([other], .next)
        model.player.next()
        #expect(model.player.currentSong?.id == "o" && model.playingPlaylist == nil)
        model.player.next()
        #expect(model.player.currentSong?.id == "t" && model.playingPlaylist != nil)
        model.library.playlists = []
        #expect(model.playingPlaylist == nil)
        model.play(songs: [song], from: model.library.favorites)
        #expect(model.playingPlaylist?.isFavorites == true)
        model.play(songs: [song])
        #expect(model.playingPlaylist == nil)
        model.player.stop()
    }
}

@MainActor
@Suite(.serialized) struct DockTests {
    private struct Screen {
        let host: NSHostingView<AnyView>
        let window: NSWindow
        let router: Router

        /// The tallest page that scrolls up and down, which is the one in front.
        @MainActor var page: NSScrollView? {
            func all(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(all) }
            return all(in: host).last { $0.frame.height > 400 }
        }
    }

    private func screen(_ configure: (Router) -> Void) -> Screen {
        let model = AppModel.preview(playing: true), router = Router()
        configure(router)
        let size = CGSize(width: 393, height: 852)
        let host = NSHostingView(rootView: AnyView(BackwaterRootView(model: model, layout: .compact, router: router).frame(width: size.width, height: size.height)))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return Screen(host: host, window: window, router: router)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
        return condition()
    }

    @Test(arguments: LibraryKind.allCases) func aPageEndsAboveTheDock(kind: LibraryKind) async throws {
        let route: Route = switch kind {
        case .albums: .album(BackwaterPreview.albums[2])
        case .artists: .artist(BackwaterPreview.artists[1])
        case .playlists: .playlist(BackwaterPreview.playlists[0])
        }
        // The way that hid the last songs: a search, then one of its results.
        let screen = screen { $0.requestSearch(); $0.browser.query = "a" }
        defer { screen.window.close() }
        #expect(await eventually { screen.router.dockHeight > 0 })
        let typing = screen.router.dockHeight
        screen.router.open(route)
        // The small player is back, so the dock is taller than while typing.
        #expect(await eventually { screen.router.dockHeight > 100 && screen.router.dockHeight != typing })
        #expect(await eventually {
            screen.host.layoutSubtreeIfNeeded()
            return screen.page.map { page in abs(page.contentInsets.bottom - screen.router.dockHeight) < 1 } ?? false
        })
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
