import AppKit
import BackwaterKit
import BackwaterUI
import SwiftUI

@main
@MainActor
enum Snapshots {
    static var output = URL(fileURLWithPath: "snapshots")
    /// Names to render, given as `--only=01,03`. Several copies of the tool can share the work.
    static var only: [String] = []

    static func main() async {
        let arguments = CommandLine.arguments.dropFirst()
        if let path = arguments.first(where: { !$0.hasPrefix("--") }) {
            output = URL(fileURLWithPath: path)
        }
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        only = arguments.first { $0.hasPrefix("--only=") }?.dropFirst(7).split(separator: ",").map(String.init) ?? []
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)

        if arguments.contains("--store") {
            await store()
        } else if arguments.contains("--store-watch") {
            await storeWatch()
        } else if arguments.contains("--live") {
            await live()
        } else {
            if !arguments.contains("--karaoke") { await catalogue() }
            if only.isEmpty { await karaoke() }
            if !arguments.contains("--karaoke") { await glances() }
        }
    }

    static func karaoke() async {
        let frames: [(String, Lyrics.KaraokeFrame)] = [
            ("40-karaoke", .init(previous: "I count the lamps from left to right", current: "And every one of them is near",
                                 upcoming: ["Salt on my hands, salt on the stairs", "A door left open to the tide", "Whatever comes, it finds us there"])),
            ("41-karaoke-start", .init(upcoming: ["The harbour keeps its breath tonight", "Ropes asleep along the pier"])),
            ("42-karaoke-long", .init(previous: "A short line before",
                                      current: "And if the river ever asks me where I went with all the letters that you never sent, I will answer slowly",
                                      upcoming: ["Unquestionably incomprehensible sentimentalities keep circling over the harbour and never come down again"])),
        ]
        for (index, (name, frame)) in frames.enumerated() {
            let cover = await AppModel.preview(playing: false).artwork.artwork(id: BackwaterPreview.albums[index * 2].coverArt ?? "", size: .large)
            guard let image = KaraokeCard.render(frame, palette: cover?.palette ?? .neutral) else { continue }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: output.appending(path: name + ".png"))
            print("wrote \(name).png")
        }
    }

    static let phone = CGSize(width: 393, height: 852)
    static let desktop = CGSize(width: 1280, height: 820)

    static func catalogue() async {
        let album = BackwaterPreview.albums[2]
        let artist = BackwaterPreview.artists[1]
        let playlist = BackwaterPreview.playlists[0]
        let favorites = AppModel.preview(playing: false).library.favorites
        var model: AppModel?

        await shot("01-main-light", phone, dark: false) { _ in }
        await shot("02-main-dark", phone, dark: true) { _ in }
        await shot("03-wall", phone, dark: false, prepare: { $0.preferences.coverSize = .wall }) { _ in }
        await shot("04-large", phone, dark: true, prepare: { $0.preferences.coverSize = .large }) { _ in }
        await shot("05-artists", phone, dark: true) { $0.show(.artists) }
        await shot("06-album", phone, dark: false) { $0.path = [.album(album)] }
        await shot("07-album-dark", phone, dark: true) { $0.path = [.album(album)] }
        await shot("27-popular", phone, dark: false, prepare: { $0.preferences.popularSongs = true }) { $0.path = [.album(album)] }
        await shot("28-popular-dark", phone, dark: true, prepare: { $0.preferences.popularSongs = true }) { $0.path = [.album(album)] }
        await shot("37-no-stars", phone, dark: false, stars: .unavailable, prepare: { $0.preferences.popularSongs = true }) { $0.path = [.album(album)] }
        await shot("38-no-stars-dark", phone, dark: true, stars: .unavailable, prepare: { $0.preferences.popularSongs = true }) { $0.path = [.album(album)] }
        await shot("39-looking-for-stars", phone, dark: false, stars: .looking, prepare: { $0.preferences.popularSongs = true }) { $0.path = [.album(album)] }
        await shot("08-artist", phone, dark: false) { $0.path = [.artist(artist)] }
        await shot("08-artist-picture", CGSize(width: 720, height: 560), dark: false, content: .picture(id: artist.coverArt ?? "", name: artist.name)) { _ in }
        await shot("09-playlists", phone, dark: false) { $0.show(.playlists) }
        await shot("10-playlist", phone, dark: true) { $0.path = [.playlist(playlist)] }
        await shot("11-favorites", phone, dark: false) { $0.path = [.playlist(favorites)] }
        await shot("12-search", phone, dark: false) { $0.requestSearch(); $0.browser.query = "ma" }
        await shot("21-filters", phone, dark: false) { $0.toggle(.downloaded) }
        await shot("22-history", phone, dark: true, hasHistory: true) { _ in }
        await shot("23-list", phone, dark: false, prepare: { $0.preferences.coverSize = .list }) { _ in }
        await shot("25-scrolled", phone, dark: false, prepare: { $0.preferences.coverSize = .wall }) { $0.startOffset = 700 }
        await shot("26-typing", phone, dark: true, prepare: { $0.preferences.coverSize = .small }) { $0.requestSearch() }
        await shot("13-now-playing", phone, dark: false) { $0.isNowPlayingPresented = true }
        await shot("13-now-playing-small", CGSize(width: 375, height: 667), dark: false) { $0.isNowPlayingPresented = true }
        await shot("14-lyrics", phone, dark: false) { $0.isNowPlayingPresented = true; $0.panel = .lyrics }
        await shot("14-lyrics-words", phone, dark: false, prepare: BackwaterPreview.timeWords) { $0.isNowPlayingPresented = true; $0.panel = .lyrics }
        await shot("43-align-lyrics", phone, dark: false, prepare: { model in
            if let song = model.player.currentSong { model.setLyricsOffset(0.3, for: song) }
        }) { $0.isNowPlayingPresented = true; $0.panel = .lyrics; $0.isAligningLyrics = true }
        await shot("15-queue", phone, dark: false) { $0.isNowPlayingPresented = true; $0.panel = .queue }
        await shot("15-queue-similar", phone, dark: false, prepare: BackwaterPreview.suggestMusic) { $0.isNowPlayingPresented = true; $0.panel = .queue }
        await shot("15-queue-radio", phone, dark: true, prepare: BackwaterPreview.startRadio) { $0.isNowPlayingPresented = true; $0.panel = .queue }
        await shot("24-queue-edit", phone, dark: false, prepare: { model = $0 }) {
            $0.isNowPlayingPresented = true
            $0.panel = .queue
            $0.queueSelection = Set((model?.player.queue.upNext ?? []).dropFirst().prefix(2).map(\.id))
        }
        await shot("16-settings", CGSize(width: 460, height: 1560), dark: false, content: .settings) { _ in }
        await shot("16-settings-dark", CGSize(width: 460, height: 1560), dark: true, hasHistory: true, content: .settings) { _ in }
        await shot("45-equalizer", CGSize(width: 460, height: 1000), dark: false, content: .settings, prepare: {
            var equalizer = Equalizer()
            for (band, gain) in [6, 4.5, 2, 0, -3, -12, 0, 3, 12, 5].enumerated() { equalizer.setGain(gain, at: band) }
            $0.setEqualizer(equalizer)
        }) { _ in }
        await shot("47-artists-by-date", phone, dark: false, prepare: { $0.preferences.artistSort = SortChoice(key: .dateAdded, ascending: false) }) { $0.show(.artists) }
        await shot("48-years", phone, dark: false, prepare: { $0.preferences.coverSize = .small; $0.preferences.albumSort = SortChoice(key: .year, ascending: false) }) { $0.startOffset = 700 }
        await shot("48-years-names", phone, dark: true, prepare: { $0.preferences.albumSort = SortChoice(key: .year, ascending: false) }) { $0.startOffset = 700 }
        await shot("49-letters", phone, dark: false, prepare: { $0.preferences.albumSort = SortChoice(key: .title, ascending: true) }) { $0.startOffset = 700 }
        await shot("49-letters-wall", phone, dark: true, prepare: { $0.preferences.coverSize = .wall; $0.preferences.albumSort = SortChoice(key: .artist, ascending: true) }) { $0.startOffset = 700 }
        // The last songs and albums must come out from under the dock.
        await shot("46-end-library", phone, dark: false, showsEnd: true) { _ in }
        await shot("46-end-album", phone, dark: false, showsEnd: true) { $0.path = [.album(album)] }
        await shot("46-end-artist", phone, dark: false, showsEnd: true) { $0.path = [.artist(artist)] }
        await shot("46-end-playlist", phone, dark: false, showsEnd: true) { $0.path = [.playlist(playlist)] }
        await shot("46-end-results", phone, dark: false, showsEnd: true) { $0.requestSearch(); $0.browser.query = "a" }
        await shot("16-settings-original", CGSize(width: 460, height: 1000), dark: false, content: .settings, prepare: { $0.preferences.serverConverts = false }) { _ in }
        await shot("19-account", phone, dark: true, content: .account) { _ in }
        await shot("19-account-gate", CGSize(width: 460, height: 1000), dark: false, content: .account, prepare: BackwaterPreview.addServer) { _ in }
        await shot("16-settings-servers", CGSize(width: 460, height: 1560), dark: false, content: .settings, prepare: BackwaterPreview.addServer) { _ in }
        await shot("17-onboarding-another", phone, dark: false, content: .addServer) { _ in }
        await shot("20-sleep-timer", phone, dark: false, prepare: {
            $0.player.setSleepTimer(.at(Date(timeIntervalSinceNow: 1500)))
            $0.preferences.lyricsSize = .extraLarge
        }) { $0.isNowPlayingPresented = true; $0.panel = .lyrics }
        await shot("50-from-playlist", phone, dark: false, prepare: BackwaterPreview.queuePlaylist) { $0.isNowPlayingPresented = true }
        await shot("50-from-playlist-small", CGSize(width: 375, height: 667), dark: false, prepare: {
            BackwaterPreview.queuePlaylist(for: $0)
            $0.player.setSleepTimer(.at(Date(timeIntervalSinceNow: 1500)))
        }) { $0.isNowPlayingPresented = true; $0.panel = .queue }
        await shot("51-without-link-album", phone, dark: false, prepare: { $0.preferences.rateYourMusic = false }) { $0.path = [.album(album)] }
        await shot("51-without-link-artist", phone, dark: true, prepare: { $0.preferences.rateYourMusic = false }) { $0.path = [.artist(artist)] }
        await shot("17-onboarding", phone, dark: false, signedOut: true) { _ in }
        await shot("18-onboarding-dark", phone, dark: true, signedOut: true) { _ in }

        await shot("29-continue", phone, dark: false, prepare: BackwaterPreview.leaveQueue) { _ in }
        await shot("36-mac-continue", desktop, dark: true, layout: .regular, prepare: BackwaterPreview.leaveQueue) { _ in }
        await shot("30-mac-home", desktop, dark: false, layout: .regular) { _ in }
        await shot("31-mac-home-dark", desktop, dark: true, layout: .regular) { _ in }
        await shot("32-mac-album", desktop, dark: false, layout: .regular) { $0.path = [.album(album)] }
        await shot("35-mac-popular", desktop, dark: false, layout: .regular, prepare: { $0.preferences.popularSongs = true }) { $0.path = [.album(album)] }
        await shot("44-mac-search", desktop, dark: false, layout: .regular) { $0.requestSearch(); $0.browser.query = "ma" }
        await shot("33-mac-downloads", desktop, dark: true, layout: .regular) { $0.toggle(.downloaded) }
        await shot("34-mac-now-playing", desktop, dark: false, layout: .regular) { $0.isNowPlayingPresented = true; $0.panel = .lyrics }
    }

    enum Content {
        case root
        case settings
        case account
        case addServer
        case picture(id: String, name: String)
    }

    static func shot(_ name: String, _ size: CGSize, dark: Bool, layout: LayoutMode = .compact, signedOut: Bool = false, hasHistory: Bool = false, stars: PreviewStars = .ready,
                     content: Content = .root, showsEnd: Bool = false, prepare: (AppModel) -> Void = { _ in }, configure: (Router) -> Void) async {
        guard only.isEmpty || only.contains(where: name.hasPrefix) else { return }
        let view = screen(size, dark: dark, layout: layout, signedOut: signedOut, hasHistory: hasHistory, stars: stars, top: layout == .compact ? 50 : 0,
                          content: content, prepare: prepare, configure: configure)
        await render(view.environment(\.keepsEndButton, true), size: size, dark: dark, name: name, showsEnd: showsEnd)
    }

    static func screen(_ size: CGSize, dark: Bool, layout: LayoutMode, signedOut: Bool = false, hasHistory: Bool = false, stars: PreviewStars = .ready, top: CGFloat,
                       content: Content = .root, prepare: (AppModel) -> Void = { _ in }, configure: (Router) -> Void) -> some View {
        let model = signedOut ? BackwaterPreview.signedOutModel() : AppModel.preview(playing: true, stars: stars)
        if !signedOut { BackwaterPreview.furnish(model, hasHistory: hasHistory) }
        prepare(model)
        let router = Router()
        configure(router)
        let view: AnyView
        switch content {
        case .root:
            view = AnyView(BackwaterRootView(model: model, layout: layout, router: router))
        case .settings:
            view = AnyView(SettingsView().environment(model).environment(router).tint(Theme.accent))
        case .account:
            view = AnyView(NavigationStack { AccountEditor() }.environment(model).environment(router).tint(Theme.accent))
        case .addServer:
            view = AnyView(BackwaterPreview.onboardingForAnotherServer.environment(model).tint(Theme.accent))
        case .picture(let id, let name):
            view = AnyView(PictureViewer(id: id, name: name).environment(model))
        }
        return view
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: top) }
            .frame(width: size.width, height: size.height)
            .background(Theme.background)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.usesSolidChrome, true)
            .scrollIndicators(.never)
    }

    static func render(_ view: some View, size: CGSize, dark: Bool, name: String, showsEnd: Bool = false, settle: Duration = .milliseconds(1600)) async {
        guard let bitmap = await draw(view, size: size, dark: dark, scale: 2, showsEnd: showsEnd, settle: settle) else { return }
        if let data = bitmap.representation(using: .png, properties: [:]) {
            try? data.write(to: output.appending(path: name + ".png"))
            print("wrote \(name).png")
        }
    }

    static func draw(_ view: some View, size: CGSize, dark: Bool, scale: CGFloat, showsEnd: Bool = false, settle: Duration = .milliseconds(1600)) async -> NSBitmapImageRep? {
        let host = NSHostingView(rootView: AnyView(view))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.isReleasedWhenClosed = false
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: settle)
        host.layoutSubtreeIfNeeded()
        if showsEnd {
            // A list learns how tall its rows are on the way, so its end moves the first time.
            for _ in 0..<3 {
                for scroll in scrollViews(in: host) {
                    guard let page = scroll.documentView else { continue }
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: page.frame.maxY + scroll.contentInsets.bottom - scroll.contentView.bounds.height))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            host.layoutSubtreeIfNeeded()
        }
        defer {
            window.contentView = nil
            window.close()
        }
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }

    static func live() async {
        let model = BackwaterPreview.liveModel()
        do {
            try await model.signIn(remote: "https://demo.navidrome.org", local: "", username: "demo", password: "demo")
        } catch {
            print("sign in failed: \(error.localizedDescription)")
            return
        }
        await model.library.refreshHome()
        await model.library.refreshLibrary()
        print("albums: \(model.library.albums.count), artists: \(model.library.artists.count), recent: \(model.library.recentlyAdded.count)")
        print("favorites: \(model.library.favorites.songCount ?? 0), play history: \(model.library.hasPlayHistory)")
        let router = Router()
        let home = BackwaterRootView(model: model, layout: .compact, router: router)
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 50) }
            .frame(width: phone.width, height: phone.height)
            .environment(\.colorScheme, .light)
            .environment(\.usesSolidChrome, true)
            .scrollIndicators(.never)
        await render(home, size: phone, dark: false, name: "50-live-home", settle: .seconds(6))
        if let album = model.library.recentlyAdded.first {
            let detailRouter = Router()
            detailRouter.path = [.album(album)]
            let detail = BackwaterRootView(model: model, layout: .compact, router: detailRouter)
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 50) }
                .frame(width: phone.width, height: phone.height)
                .environment(\.colorScheme, .dark)
                .environment(\.usesSolidChrome, true)
                .scrollIndicators(.never)
            await render(detail, size: phone, dark: true, name: "51-live-album", settle: .seconds(6))
            let songs = await model.library.songs(forAlbum: album)
            print("songs in \(album.name): \(songs.count)")
            if let song = songs.first {
                var lyrics: Lyrics?
                for await words in model.library.lyrics(for: song) { lyrics = words }
                print("lyrics for \(song.title): \(lyrics?.lines.count ?? 0) lines, synced: \(lyrics?.isSynced ?? false)")
                model.player.isMuted = true
                model.player.play(songs)
                try? await Task.sleep(for: .seconds(6))
                print("playing: \(model.player.isPlaying), time: \(model.player.clock.time), duration: \(model.player.clock.duration), failure: \(model.player.failure ?? "none")")
                let playingRouter = Router()
                playingRouter.isNowPlayingPresented = true
                let playing = BackwaterRootView(model: model, layout: .compact, router: playingRouter)
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 50) }
                    .frame(width: phone.width, height: phone.height)
                    .environment(\.usesSolidChrome, true)
                await render(playing, size: phone, dark: true, name: "52-live-now-playing", settle: .seconds(3))
                model.player.stop()
            }
        }
        await model.signOut()
    }
}
