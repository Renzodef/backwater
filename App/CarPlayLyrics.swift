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
}
#endif
