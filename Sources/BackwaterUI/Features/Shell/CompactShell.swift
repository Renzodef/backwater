import BackwaterKit
import SwiftUI

struct CompactShell: View {
    let namespace: Namespace.ID

    @Environment(Router.self) private var router

    init(namespace: Namespace.ID) {
        self.namespace = namespace
    }

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            LibraryView().routeDestinations()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Dock(namespace: namespace)
        }
        // Only the search field rises with the keyboard. Naming a playlist leaves the page where it is.
        .ignoresSafeArea(.keyboard, edges: router.isSearchFocused ? [] : .bottom)
    }
}

/// The player and the search field in one card, on every page.
struct Dock: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let isTyping = router.isSearchFocused
        let offer = isTyping ? nil : model.queueElsewhere
        let showsPlayer = model.player.currentSong != nil && !isTyping && offer == nil
        VStack(spacing: Theme.Space.medium) {
            if isTyping {
                FilterStrip()
                    .transition(.opacity)
            }
            VStack(spacing: 0) {
                if let offer {
                    ContinueRow(offer: offer)
                        .transition(.opacity)
                } else if showsPlayer {
                    MiniPlayer(namespace: namespace)
                        .transition(.opacity)
                    MiniProgress(clock: model.player.clock)
                        .padding(.horizontal, Theme.Space.standard)
                }
                SearchField()
            }
            .chrome(in: .rect(cornerRadius: Theme.Radius.dock))
            .padding(.horizontal, Theme.Space.medium)
        }
        .padding(.top, Theme.Space.small)
        .padding(.bottom, isTyping ? Theme.Space.small : Theme.Space.tight)
        .animation(Theme.Motion.settle, value: showsPlayer)
        .animation(Theme.Motion.settle, value: offer)
        .animation(Theme.Motion.settle, value: isTyping)
    }
}

struct MiniPlayer: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        if let song = model.player.currentSong {
            HStack(spacing: Theme.Space.tight) {
                Button {
                    router.showNowPlaying()
                } label: {
                    HStack(spacing: Theme.Space.medium) {
                        ArtworkView(id: song.coverArt, size: .thumbnail, cornerRadius: 5)
                            .frame(width: 40, height: 40)
                        #if os(iOS)
                            .matchedTransitionSource(id: "nowPlaying", in: namespace)
                        #endif
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                            Text(song.artist ?? "")
                                .font(.footnote)
                                .foregroundStyle(Theme.inkSoft)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                .accessibilityHint("Opens the player")
                PlayPauseButton(font: .title3, frame: 44)
                    .foregroundStyle(Theme.ink)
                Button("Next", systemImage: "forward.fill") { model.player.next() }
                    .font(.body)
                    .buttonStyle(IconButtonStyle(size: 44))
                    .foregroundStyle(Theme.ink)
            }
            .padding(.leading, 10)
            .padding(.trailing, Theme.Space.tight)
            .padding(.vertical, Theme.Space.small)
        }
    }
}

struct MiniProgress: View {
    let clock: PlaybackClock

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.hairline)
                Capsule().fill(Theme.accent)
                    .frame(width: max(0, proxy.size.width * clock.progress))
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}
