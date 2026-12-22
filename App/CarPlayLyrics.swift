#if os(iOS) && CARPLAY_LYRICS
import CarPlay
import BackwaterKit
import BackwaterUI
import UIKit

@MainActor
enum CarPlayLyrics {
    private static var presenter: Presenter?

    static func install() {
        CarPlayController.nowPlayingButtonProviders.append { controller in
            guard let image = UIImage(systemName: "quote.bubble") else { return [] }
            return [CPNowPlayingImageButton(image: image) { _ in
                let presenter = Presenter(controller: controller)
                Self.presenter = presenter
                presenter.show()
            }]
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
                lines = lyrics.window(at: player.clock.time, count: lineCount)
            } else {
                lines = Array(lyrics.lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
                    .prefix(CPListTemplate.maximumItemCount))
            }
            let current = player.lyricIndex.flatMap { lyrics.lines.indices.contains($0) ? lyrics.lines[$0].id : nil }
            let items = lines.map { line in
                let item = CPListItem(text: line.text, detailText: nil)
                item.isPlaying = lyrics.isSynced && line.id == current
                item.handler = { _, completion in
                    if let start = line.start { player.seek(to: start) }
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
