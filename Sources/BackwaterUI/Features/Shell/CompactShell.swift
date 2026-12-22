import BackwaterKit
import SwiftUI

struct CompactShell: View {
    let namespace: Namespace.ID

    @Environment(Router.self) private var router
    @State private var isKeyboardVisible = false

    init(namespace: Namespace.ID) {
        self.namespace = namespace
    }

    var body: some View {
        @Bindable var router = router
        ZStack {
            TabStack(tab: .home, path: $router.homePath) { HomeView() }
            TabStack(tab: .library, path: $router.libraryPath) { LibraryView() }
            TabStack(tab: .search, path: $router.searchPath) { SearchView() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isKeyboardVisible {
                Dock(namespace: namespace)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.settle, value: isKeyboardVisible)
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        #endif
    }
}

private struct TabStack<Root: View>: View {
    let tab: AppTab
    @Binding var path: [Route]
    @ViewBuilder var root: Root

    @Environment(Router.self) private var router

    var body: some View {
        let isActive = router.tab == tab
        NavigationStack(path: $path) {
            root.routeDestinations()
        }
        .opacity(isActive ? 1 : 0)
        .allowsHitTesting(isActive)
        .accessibilityHidden(!isActive)
    }
}

struct Dock: View {
    let namespace: Namespace.ID

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let hasSong = model.player.currentSong != nil
        VStack(spacing: 0) {
            if hasSong {
                MiniPlayer(namespace: namespace)
                    .transition(.opacity)
                MiniProgress(clock: model.player.clock)
                    .padding(.horizontal, Theme.Space.standard)
            }
            HStack(spacing: 0) {
                ForEach(AppTab.allCases, id: \.self) { tab in
                    DockTab(tab: tab, isSelected: router.tab == tab) { router.select(tab) }
                }
            }
            .frame(height: 50)
        }
        .chrome(in: .rect(cornerRadius: Theme.Radius.dock))
        .padding(.horizontal, Theme.Space.medium)
        .padding(.bottom, Theme.Space.tight)
        .animation(Theme.Motion.settle, value: hasSong)
    }
}

private struct DockTab: View {
    let tab: AppTab
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text(tab.title)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(1.6)
                    .foregroundStyle(isSelected ? Theme.ink : Theme.inkSoft)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 4, height: 4)
                    .opacity(isSelected ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .animation(Theme.Motion.quick, value: isSelected)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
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
