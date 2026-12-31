import BackwaterKit
import SwiftUI

/// The one screen of the app, the same on every device.
struct Shell: View {
    let namespace: Namespace.ID

    @Environment(Router.self) private var router
    @Environment(\.layoutMode) private var layoutMode

    var body: some View {
        @Bindable var router = router
        ZStack(alignment: .bottom) {
            NavigationStack(path: $router.path) {
                LibraryView()
                    .endsAboveDock()
                    .routeDestinations()
                    .toolbar {
                        // On a phone it is on the page itself, where it takes no extra room.
                        if layoutMode == .regular {
                            ToolbarItem(placement: .primaryAction) {
                                Button("Settings", systemImage: "gearshape") { router.isSettingsPresented = true }
                            }
                        }
                    }
            }
            Dock(namespace: namespace)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { router.dockHeight = $0 }
        }
        // Only the search field rises with the keyboard. Naming a playlist leaves the page where it is.
        .ignoresSafeArea(.keyboard, edges: router.isSearchFocused ? [] : .bottom)
    }
}

extension View {
    /// Leaves room at the end of a page for what the dock covers.
    /// Every page does this itself, because an inset around a navigation stack does not always reach the pages opened in it.
    func endsAboveDock() -> some View { modifier(EndsAboveDock()) }
}

private struct EndsAboveDock: ViewModifier {
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, router.dockHeight)
    }
}

/// The player and the search field in one card, on every page.
struct Dock: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.layoutMode) private var layoutMode

    var body: some View {
        let selection = router.selection
        let isTyping = router.isSearchFocused
        // On a phone the keyboard needs the room.
        let isTight = isTyping && layoutMode == .compact
        let offer = isTight ? nil : model.queueElsewhere
        let showsPlayer = model.player.currentSong != nil && !isTight && offer == nil
        VStack(spacing: Theme.Space.medium) {
            if isTyping, !router.browser.usefulFilters.isEmpty {
                FilterStrip()
                    .transition(.opacity)
            }
            VStack(spacing: 0) {
                if let selection {
                    SelectionBar(selection: selection)
                        .transition(.opacity)
                } else if let offer {
                    ContinueRow(offer: offer)
                        .transition(.opacity)
                } else if showsPlayer {
                    if layoutMode == .compact {
                        MiniPlayer(namespace: namespace)
                            .transition(.opacity)
                    } else {
                        PlayerBar(namespace: namespace)
                            .transition(.opacity)
                        Hairline()
                            .padding(.horizontal, Theme.Space.screen)
                    }
                }
                if selection == nil {
                    SearchField()
                        .transition(.opacity)
                }
            }
            .chrome(in: .rect(cornerRadius: Theme.Radius.dock))
            .padding(.horizontal, Theme.Space.medium)
        }
        .frame(maxWidth: layoutMode == .compact ? .infinity : 880)
        .padding(.top, Theme.Space.small)
        .padding(.bottom, layoutMode == .regular ? Theme.Space.medium : isTyping ? Theme.Space.small : Theme.Space.tight)
        .animation(Theme.Motion.settle, value: showsPlayer)
        .animation(Theme.Motion.settle, value: offer)
        .animation(Theme.Motion.settle, value: selection == nil)
        .animation(Theme.Motion.settle, value: isTyping)
    }
}

struct MiniPlayer: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    /// Where a finger on the bar is in the song.
    @State private var dragTime: TimeInterval?

    var body: some View {
        if let song = model.player.currentSong {
            VStack(spacing: 0) {
                controls(song)
                    .padding(.leading, 10)
                    .padding(.trailing, Theme.Space.tight)
                    .padding(.top, Theme.Space.small)
                Scrubber(clock: model.player.clock, showsTimes: false, ignoresTaps: true) { dragTime = $0 } onSeek: { model.player.seek(to: $0) }
                    .frame(height: 24)
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, Theme.Space.standard)
            }
        }
    }

    private func controls(_ song: Song) -> some View {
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
                            .shrinksToFit(lines: 3)
                        Group {
                            if let dragTime {
                                Text(verbatim: "\(Formatting.duration(dragTime)) / \(Formatting.duration(model.player.clock.duration))")
                                    .monospacedDigit()
                            } else {
                                Text(song.artist ?? "")
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSoft)
                        .shrinksToFit(lines: 2)
                    }
                    .multilineTextAlignment(.leading)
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
    }
}
