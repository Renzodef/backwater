import BackwaterKit
import SwiftUI

public struct BackwaterRootView: View {
    private let model: AppModel
    private let forcedLayout: LayoutMode?

    @State private var router: Router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase

    public init(model: AppModel, layout: LayoutMode? = nil, router: Router? = nil) {
        self.model = model
        forcedLayout = layout
        self.router = router ?? Router(kind: model.preferences.libraryKind)
    }

    private var layout: LayoutMode {
        if let forcedLayout { return forcedLayout }
        #if os(macOS)
        return .regular
        #else
        return sizeClass == .regular ? .regular : .compact
        #endif
    }

    private var scheme: ColorScheme? {
        switch model.preferences.appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    public var body: some View {
        ZStack {
            Rectangle().fill(Theme.background).ignoresSafeArea()
            switch model.phase {
            case .launching:
                BrandMark(size: 64)
                    .transition(.opacity)
            case .signedOut:
                OnboardingView()
                    .transition(.opacity)
            case .ready:
                ShellHost()
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.settle, value: model.phase)
        .environment(model)
        .environment(router)
        .environment(\.layoutMode, layout)
        .tint(Theme.accent)
        .preferredColorScheme(scheme)
        .task { await model.start() }
        .onChange(of: model.phase) { _, phase in
            if phase == .signedOut { router.reset(kind: .albums) }
        }
        .onChange(of: model.profile?.id) { old, _ in
            // The pages that are open belong to the server that was left.
            if old != nil { router.reset(kind: model.preferences.libraryKind) }
        }
        .onChange(of: model.closings) { router.reset(kind: model.preferences.libraryKind) }
        .onChange(of: router.browser.kind) { _, kind in model.preferences.libraryKind = kind }
        .onChange(of: scenePhase) { _, value in
            if value == .active { model.appBecameActive() }
        }
        #if os(iOS)
        // Sent once the last window is gone, while `scenePhase` speaks for this window only.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            model.appEnteredBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            model.appWillLeave()
        }
        #endif
    }
}

struct ShellHost: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.layoutMode) private var layoutMode
    @Namespace private var namespace

    var body: some View {
        @Bindable var router = router
        Shell(namespace: namespace)
        #if os(iOS)
        .fullScreenCover(isPresented: $router.isNowPlayingPresented) {
            NowPlayingView()
                .navigationTransition(.zoom(sourceID: "nowPlaying", in: namespace))
                .modifier(PlaylistPickerPresenter(isActive: true))
                .modifier(SpaceAlert(isActive: true))
                .modifier(RemovalAlert(isActive: true))
                .overlay(alignment: .top) { NoticeBanner() }
                .environment(model)
                .environment(router)
                .environment(\.layoutMode, layoutMode)
        }
        .modifier(PlaylistPickerPresenter(isActive: !router.isNowPlayingPresented))
        .modifier(SpaceAlert(isActive: !router.isNowPlayingPresented))
        .modifier(RemovalAlert(isActive: !router.isNowPlayingPresented && !router.isSettingsPresented))
        #else
        .overlay {
            if router.isNowPlayingPresented {
                NowPlayingView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.settle, value: router.isNowPlayingPresented)
        .modifier(PlaylistPickerPresenter(isActive: true))
        .modifier(SpaceAlert(isActive: true))
        .modifier(RemovalAlert(isActive: !router.isSettingsPresented))
        #endif
        .sheet(isPresented: $router.isSettingsPresented) {
            SettingsView()
                .modifier(RemovalAlert(isActive: true))
                .environment(model)
                .environment(router)
        }
        .sheet(isPresented: $router.isDownloadsPresented) {
            DownloadsView()
                .environment(model)
        }
        .overlay(alignment: .top) { NoticeBanner() }
        .background {
            Button("Search") { router.requestSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

private struct PlaylistPickerPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    let isActive: Bool

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { isActive && router.playlistPickerSongs != nil },
                                           set: { if !$0 { router.playlistPickerSongs = nil } })) {
            PlaylistPickerSheet(songs: router.playlistPickerSongs ?? [])
                .environment(model)
                .environment(router)
        }
    }
}

struct NoticeBanner: View {
    @Environment(AppModel.self) private var model

    /// A search for stars is mentioned for as long as it takes.
    private var notice: String? {
        model.library.notice ?? model.player.failure ?? (model.starSearches > 0 ? String(localized: "Finding the stars…") : nil)
    }

    var body: some View {
        ZStack {
            if let notice {
                Text(verbatim: notice)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Space.standard)
                    .padding(.vertical, Theme.Space.medium)
                    .chrome(in: .capsule)
                    .padding(.horizontal, Theme.Space.large)
                    .padding(.top, Theme.Space.small)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(4))
                        guard !Task.isCancelled else { return }
                        model.library.notice = nil
                        model.player.clearFailure()
                    }
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(Theme.Motion.settle, value: notice)
    }
}

extension View {
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            Group {
                switch route {
                case .album(let album): AlbumDetailView(album: album)
                case .artist(let artist): ArtistDetailView(artist: artist)
                case .playlist(let playlist): PlaylistDetailView(playlist: playlist)
                case .shelf(let row): ShelfView(row: row)
                }
            }
            .endsAboveDock()
        }
    }
}
