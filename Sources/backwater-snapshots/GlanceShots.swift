import AppKit
import BackwaterGlance
import BackwaterKit
import BackwaterUI
import BackwaterWatch
import SwiftUI

/// The widget and the watch app, drawn on this Mac. They show the layout, not how the system frames it.
extension Snapshots {
    static func glances() async {
        let songs = BackwaterPreview.songs(of: BackwaterPreview.albums[0])
        let covers = await watchCovers()
        let cover = covers[songs[0].coverArt ?? ""]
        let playing = GlanceEntry(glance: glance, cover: cover), empty = GlanceEntry(glance: nil, cover: nil)
        let small = CGSize(width: 170, height: 170), medium = CGSize(width: 364, height: 170)

        for (name, entry, symbol) in [("50-widget", playing, "pause.fill"), ("51-widget-empty", empty, "play.fill")] {
            await tile(name + "-small", small, corner: 24) { SmallGlance(entry: entry) { GlanceButton(symbol: symbol) } }
            await tile(name + "-medium", medium, corner: 24) {
                MediumGlance(entry: entry) { GlanceButton(symbol: symbol); GlanceButton(symbol: "forward.fill") }
            }
        }

        let model = watch(covers: covers)
        let album = WatchItem.album(BackwaterPreview.albums[1])
        for (suffix, size) in [("", CGSize(width: 208, height: 248)), ("-small", CGSize(width: 162, height: 197))] {
            await tile("60-watch-home" + suffix, size, top: 30) { NavigationStack { WatchHome(model: model) } }
            await tile("61-watch-album" + suffix, size, top: 30) { ItemPage(model: model, item: album) {} }
            await tile("62-watch-add" + suffix, size, top: 30) { AddPage(model: model) }
            await tile("63-watch-phone" + suffix, size) { PhonePage(model: model) }
        }
        let fresh = WatchModel.preview(phone: nil)
        await tile("64-watch-empty", CGSize(width: 208, height: 248), top: 30) { NavigationStack { WatchHome(model: fresh) } }
    }

    private static var glance: Glance {
        let song = BackwaterPreview.songs(of: BackwaterPreview.albums[0])[0]
        return Glance(title: song.title, artist: song.artist ?? "", isPlaying: true, colors: [[0.20, 0.26, 0.25], [0.07, 0.09, 0.09]])
    }

    static func watchCovers() async -> [String: CGImage] {
        let loader = AppModel.preview(playing: false).artwork
        var covers: [String: CGImage] = [:]
        for album in BackwaterPreview.albums.prefix(8) {
            if let id = album.coverArt { covers[id] = await loader.artwork(id: id, size: .large)?.image }
        }
        return covers
    }

    /// A watch with some music on it, next to an iPhone that plays.
    static func watch(covers: [String: CGImage], arriving: Int = 3) -> WatchModel {
        let songs = BackwaterPreview.songs(of: BackwaterPreview.albums[0])
        let data = covers[songs[0].coverArt ?? ""].flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [:]) }
        let phone = WristState(isSignedIn: true, glance: glance, cover: data)
        let playlist = WatchItem.playlist(BackwaterPreview.playlists[0])
        let albums = BackwaterPreview.albums.map(WatchItem.album)
        return WatchModel.preview(phone: phone, playlists: BackwaterPreview.playlists.map(WatchItem.playlist), albums: Array(albums.prefix(8)), covers: covers, kept: [
            (playlist, Array(songs.prefix(3))), (albums[1], BackwaterPreview.songs(of: BackwaterPreview.albums[1])), (albums[2], BackwaterPreview.songs(of: BackwaterPreview.albums[2])),
        ], arriving: arriving)
    }

    private static func tile(_ name: String, _ size: CGSize, corner: CGFloat = 40, top: CGFloat = 0, @ViewBuilder content: () -> some View) async {
        guard only.isEmpty || only.contains(where: name.hasPrefix) else { return }
        let view = content()
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: top) }
            .frame(width: size.width, height: size.height)
            .background(.black)
            .clipShape(.rect(cornerRadius: corner))
            .environment(\.colorScheme, .dark)
            .scrollIndicators(.never)
        await render(view, size: size, dark: true, name: name, settle: .milliseconds(400))
    }
}
