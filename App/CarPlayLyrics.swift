#if os(iOS) && CARPLAY_LYRICS
import CarPlay
import BackwaterKit
import BackwaterUI
import UIKit

@MainActor
enum CarPlayLyrics {
    private static let karaoke = Karaoke()

    static func install() {
        CarPlayController.nowPlayingButtonProviders.append { karaoke.button(for: $0).map { [$0] } ?? [] }
        CarPlayController.disconnectHandlers.append { karaoke.detach(from: $0) }
    }

    /// The line being sung over the whole car screen. While the car shows its dashboard or another app,
    /// the line is where the artist would be.
    @MainActor
    final class Karaoke {
        private static let key = "carplay.karaoke"
        /// Two lines of large text on the narrowest car screens.
        private static let room = 46

        private weak var controller: CarPlayController?
        private var screen: CarPlayTextScreen?
        /// Where CarPlay refuses the full screen, the lyrics take the place of the cover.
        private var usesCover = if #available(iOS 26.4, *) { false } else { true }
        private var drawing: Task<Void, Never>?
        private var nextPart: Task<Void, Never>?
        private var words: (lyrics: Lyrics, parts: LyricParts?)?
        private var background: (cover: CGImage, image: UIImage)?
        private var isOn = UserDefaults.standard.bool(forKey: key) {
            didSet { UserDefaults.standard.set(isOn, forKey: Self.key) }
        }

        func button(for controller: CarPlayController) -> CPNowPlayingButton? {
            attach(to: controller)
            guard controller.model.player.lyrics?.isSynced == true, let image = UIImage(systemName: "music.microphone") else { return nil }
            let button = CPNowPlayingImageButton(image: image) { [weak self] _ in self?.tapped() }
            button.isSelected = isOn
            return button
        }

        func detach(from controller: CarPlayController) {
            guard self.controller === controller else { return }
            drawing?.cancel()
            nextPart?.cancel()
            controller.model.player.nowPlayingOverride = .init()
            screen = nil
            self.controller = nil
        }

        private func attach(to controller: CarPlayController) {
            guard self.controller !== controller else { return }
            self.controller = controller
            controller.observe { [weak controller] in
                guard let player = controller?.model.player else { return }
                _ = player.queue.current?.id
                _ = player.isPlaying
                _ = player.lyricIndex
                _ = player.lyricsState
                _ = player.artwork?.palette
            } onChange: { [weak self] in self?.refresh() }
            refresh()
        }

        private func tapped() {
            guard let controller else { return }
            if isOn, usesCover { return turnOff() }
            // A second tap may come before the screen is there.
            guard screen == nil else { return }
            isOn = true
            Task { [self] in
                let screen = CarPlayTextScreen(controller: controller)
                screen.onClose = { [weak self] in self?.turnOff() }
                self.screen = screen
                let isShown = await screen.open(page())
                if !isShown, self.screen === screen { self.screen = nil }
                usesCover = !isShown
                refresh()
                controller.reloadNowPlayingButtons()
            }
        }

        private func turnOff() {
            isOn = false
            screen = nil
            refresh()
            controller?.reloadNowPlayingButtons()
        }

        private func refresh() {
            drawing?.cancel()
            nextPart?.cancel()
            guard let player = controller?.model.player else { return }
            guard isOn, let parts = parts(of: player) else {
                player.nowPlayingOverride = .init()
                if isOn { screen?.show(page()) }
                return
            }
            let index = parts.index(line: player.lyricIndex, at: player.lyricsTime)
            let line = index.flatMap { parts.parts[$0].text }
            if usesCover, let frame = player.lyrics?.karaokeFrame(at: player.lyricIndex) {
                draw(frame, line, for: player)
            } else {
                player.nowPlayingOverride = .init(subtitle: line)
            }
            screen?.show(page())
            // The player says when a new line begins, but knows nothing of the parts of a long one.
            if player.isPlaying, let wait = parts.wait(after: index, at: player.lyricsTime) {
                nextPart = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(wait + 0.02))
                    if !Task.isCancelled { self?.refresh() }
                }
            }
        }

        private func draw(_ frame: Lyrics.KaraokeFrame, _ line: String?, for player: Player) {
            let palette = player.artwork?.palette ?? .neutral
            drawing = Task {
                let image = await Task.detached(priority: .userInitiated) { KaraokeCard.render(frame, palette: palette) }.value
                guard !Task.isCancelled else { return }
                player.nowPlayingOverride = .init(subtitle: line, artwork: image)
            }
        }

        private func parts(of player: Player) -> LyricParts? {
            guard let lyrics = player.lyrics else { return nil }
            if words?.lyrics != lyrics { words = (lyrics, LyricParts(lyrics, limit: Self.room)) }
            return words?.parts
        }

        /// The line now and the ones after it. Before the first line, and for songs without timed lyrics, the name of the song.
        private func page() -> CarPlayTextScreen.Page {
            guard let player = controller?.model.player, let item = player.queue.current else { return .init(cards: []) }
            let background = background(of: player)
            let song = "\(item.id)\(background == nil ? "" : "+")"
            let name = [item.song.title, item.song.artist].compactMap(\.self).joined(separator: "\n")
            var cards = [TextDeck.Card(id: song, text: name)]
            if let parts = parts(of: player) {
                let index = parts.index(line: player.lyricIndex, at: player.lyricsTime)
                let coming = parts.parts.enumerated().dropFirst(index ?? 0).prefix(TextDeck.room).map { offset, part in
                    TextDeck.Card(id: "\(song)-\(offset)", text: part.text ?? "\u{266A}")
                }
                cards = index == nil ? cards + coming : coming
            }
            return .init(cards: cards, background: background)
        }

        private func background(of player: Player) -> UIImage? {
            guard let cover = player.artwork?.image else { return nil }
            if let background, background.cover === cover { return background.image }
            let side = CGSize(width: 240, height: 240)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: side, format: format).image { _ in
                UIImage(cgImage: cover).draw(in: CGRect(origin: .zero, size: side))
            }
            background = (cover, image)
            return image
        }
    }
}
#endif
