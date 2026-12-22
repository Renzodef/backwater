#if os(iOS) && CARPLAY_LYRICS
import CarPlay
import BackwaterKit
import BackwaterUI
import UIKit

@MainActor
enum CarPlayLyrics {
    private static var presenter: Presenter?
    private static let karaoke = Karaoke()

    static func install() {
        CarPlayController.nowPlayingButtonProviders.append { controller in
            var buttons: [CPNowPlayingButton] = []
            if let button = karaoke.button(for: controller) { buttons.append(button) }
            if let image = UIImage(systemName: "quote.bubble") {
                buttons.append(CPNowPlayingImageButton(image: image) { _ in
                    let presenter = Presenter(controller: controller)
                    Self.presenter = presenter
                    presenter.show()
                })
            }
            return buttons
        }
        CarPlayController.disconnectHandlers.append { karaoke.detach(from: $0) }
    }

    /// Replaces the cover on the Now Playing screen with the line being sung.
    @MainActor
    final class Karaoke {
        private static let key = "carplay.karaoke"

        private weak var controller: CarPlayController?
        private var drawing: Task<Void, Never>?
        private var isOn = UserDefaults.standard.bool(forKey: key)

        func button(for controller: CarPlayController) -> CPNowPlayingButton? {
            attach(to: controller)
            guard controller.model.player.lyrics?.isSynced == true, let image = UIImage(systemName: "music.microphone") else { return nil }
            let button = CPNowPlayingImageButton(image: image) { [weak self, weak controller] _ in
                guard let self else { return }
                isOn.toggle()
                UserDefaults.standard.set(isOn, forKey: Self.key)
                refresh()
                controller?.reloadNowPlayingButtons()
            }
            button.isSelected = isOn
            return button
        }

        func detach(from controller: CarPlayController) {
            guard self.controller === controller else { return }
            drawing?.cancel()
            controller.model.player.nowPlayingArtworkOverride = nil
            self.controller = nil
        }

        private func attach(to controller: CarPlayController) {
            guard self.controller !== controller else { return }
            self.controller = controller
            controller.observe { [weak controller] in
                guard let player = controller?.model.player else { return }
                _ = player.lyricIndex
                _ = player.lyricsState
                _ = player.artwork?.palette
            } onChange: { [weak self] in self?.refresh() }
            refresh()
        }

        private func refresh() {
            drawing?.cancel()
            guard let player = controller?.model.player else { return }
            guard isOn, let frame = player.lyrics?.karaokeFrame(at: player.lyricIndex) else {
                if player.nowPlayingArtworkOverride != nil { player.nowPlayingArtworkOverride = nil }
                return
            }
            let palette = player.artwork?.palette ?? .neutral
            drawing = Task {
                let image = await Task.detached(priority: .userInitiated) { KaraokeCard.render(frame, palette: palette) }.value
                guard !Task.isCancelled else { return }
                player.nowPlayingArtworkOverride = image
            }
        }
    }

    @MainActor
    final class Presenter {
        private let controller: CarPlayController
        private let template = CPListTemplate(title: String(localized: "Lyrics"), sections: [])
        private let lineCount = 6

        init(controller: CarPlayController) {
            self.controller = controller
            template.emptyViewTitleVariants = [String(localized: "No lyrics")]
            template.emptyViewSubtitleVariants = [String(localized: "Your server has no lyrics for this song.")]
        }

        func show() {
            reload()
            controller.observe { [weak self] in self?.read() } onChange: { [weak self] in self?.reload() }
            controller.push(template)
        }

        private func read() {
            let player = controller.model.player
            _ = player.lyricIndex
            _ = player.lyricsState
            _ = player.currentSong?.id
        }

        private func reload() {
            let player = controller.model.player
            guard let lyrics = player.lyrics else {
                template.updateSections([])
                return
            }
            let lines: [LyricLine]
            if lyrics.isSynced {
                lines = lyrics.window(at: player.lyricTime, count: lineCount)
            } else {
                lines = Array(lyrics.lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
                    .prefix(CPListTemplate.maximumItemCount))
            }
            let current = player.lyricIndex.flatMap { lyrics.lines.indices.contains($0) ? lyrics.lines[$0].id : nil }
            let items = lines.map { line in
                let item = CPListItem(text: line.text, detailText: nil)
                item.isPlaying = lyrics.isSynced && line.id == current
                item.handler = { _, completion in
                    if let start = line.start { player.seek(toLyric: start) }
                    completion()
                }
                return item
            }
            let title = player.currentSong?.title
            template.updateSections(items.isEmpty ? [] : [CPListSection(items: items, header: title, sectionIndexTitle: nil)])
        }
    }
}
#endif
