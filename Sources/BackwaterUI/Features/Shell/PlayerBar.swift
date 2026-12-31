import BackwaterKit
import SwiftUI

/// The small player where there is room for more.
struct PlayerBar: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let player = model.player
        if let song = player.currentSong {
            HStack(spacing: Theme.Space.large) {
                Button {
                    router.showNowPlaying()
                } label: {
                    HStack(spacing: Theme.Space.medium) {
                        ArtworkView(id: song.coverArt, size: .thumbnail, cornerRadius: 5)
                            .frame(width: 48, height: 48)
                        #if os(iOS)
                            .matchedTransitionSource(id: "nowPlaying", in: namespace)
                        #endif
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.ink)
                                .shrinksToFit(lines: 2)
                            Text(song.artist ?? "")
                                .font(.footnote)
                                .foregroundStyle(Theme.inkSoft)
                                .shrinksToFit(lines: 2)
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle(scale: 0.99))
                .accessibilityHint("Opens the player")

                VStack(spacing: 0) {
                    HStack(spacing: Theme.Space.small) {
                        Button("Previous", systemImage: "backward.fill") { player.previous() }
                            .buttonStyle(IconButtonStyle(size: 40))
                        PlayPauseButton(font: .title2, frame: 44)
                        Button("Next", systemImage: "forward.fill") { player.next() }
                            .buttonStyle(IconButtonStyle(size: 40))
                    }
                    .foregroundStyle(Theme.ink)
                    Scrubber(clock: player.clock, showsTimes: false) { player.seek(to: $0) }
                        .frame(height: 14)
                        .foregroundStyle(Theme.ink)
                }
                .frame(maxWidth: 420)

                HStack(spacing: Theme.Space.tight) {
                    FavoriteButton(song: song)
                    Button("Lyrics", systemImage: "text.quote") { router.showNowPlaying(.lyrics) }
                        .buttonStyle(IconButtonStyle(size: 40))
                    Button("Queue", systemImage: "list.bullet") { router.showNowPlaying(.queue) }
                        .buttonStyle(IconButtonStyle(size: 40))
                }
                .foregroundStyle(Theme.inkSoft)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.vertical, Theme.Space.small)
        }
    }
}
