import BackwaterKit
import SwiftUI

/// Where the list is, kept apart so that scrolling does not redraw the screen.
@MainActor
@Observable
final class Viewport {
    @ObservationIgnored var visible: [String] = []
    private(set) var stop = 0

    func follow(_ visible: [String], in listing: Listing) {
        self.visible = visible
        guard let first = visible.compactMap(listing.position).min(), let stop = listing.stop(at: first), stop != self.stop else { return }
        self.stop = stop
    }
}

/// A pinch in progress. Letting go of it must not open the album under the finger.
@MainActor
final class Pinch {
    var base: CGFloat = 1
    var album: Album?
    var anchor = UnitPoint.center
    var isActive = false
    private var ended = Date.distantPast

    var blocksTaps: Bool { isActive || Date().timeIntervalSince(ended) < 0.25 }

    func begin(at anchor: UnitPoint, on album: Album?) {
        isActive = true
        base = 1
        self.anchor = anchor
        self.album = album
    }

    func end() {
        isActive = false
        ended = Date()
    }
}

/// The main screen: what is pinned, then the whole library in one list.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.layoutMode) private var layoutMode
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var listing = Listing()
    @State private var hasListing = false
    @State private var isBuilding = false
    @State private var scroll = ScrollPosition(idType: String.self)
    @State private var size = CGSize.zero
    @State private var topHeight: CGFloat = 0
    @State private var isPastTop = false
    @State private var stretch: CGFloat = 1
    @State private var viewport = Viewport()
    @State private var pinch = Pinch()
    /// Goes back to false also when the system takes the touches away, which never reaches `onEnded`.
    @GestureState private var isPinching = false
    @State private var editor = PlaylistEditor()

    @ScaledMetric(relativeTo: .title2) private var barHeight: CGFloat = 48

    init() {}

    private var arrangement: Arrangement { arrangement(for: model.preferences.coverSize) }

    private func arrangement(for size: CoverSize) -> Arrangement {
        size.arrangement(width: self.size.width - Theme.Space.screen * 2, layout: layoutMode, needsRoom: typeSize.isAccessibilitySize)
    }

    var body: some View {
        let browser = router.browser
        ZStack(alignment: .top) {
            library
                .opacity(browser.isShowingResults ? 0 : 1)
                .allowsHitTesting(!browser.isShowingResults)
                .accessibilityHidden(browser.isShowingResults)
            if browser.isSearching {
                ResultsView()
                    .opacity(browser.isShowingResults ? 1 : 0)
                    .allowsHitTesting(browser.isShowingResults)
                    .accessibilityHidden(!browser.isShowingResults)
            }
            // Text must not run under the clock.
            Color.clear.frame(height: 0).background(Theme.background, ignoresSafeAreaEdges: .top)
        }
        .background(Theme.background)
        .background { ListingBuilder(arrangement: arrangement, isBuilding: $isBuilding) { show($0) } }
        .onChange(of: arrangement) { _, value in listing.arrange(value) }
        .onChange(of: isPinching) { _, value in if !value { endPinch() } }
        .onChange(of: model.preferences.home.shownKinds, initial: true) { _, kinds in
            if !kinds.contains(browser.kind), let first = kinds.first { router.show(first) }
        }
        .modifier(PlaylistDialogs(editor: editor))
        .environment(editor)
        .screenTitle("Library")
        #if os(iOS)
        .toolbarVisibility(layoutMode == .compact ? .hidden : .automatic, for: .navigationBar)
        #endif
    }

    private var library: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HomeRows()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 }
                KindPivot()
                    .padding(.top, model.preferences.home.shownRows.isEmpty ? 0 : Theme.Space.standard)
                ListingControls(listing: listing) { changeSize(to: $0) }
                    .padding(.bottom, Theme.Space.medium)
                ListingPlaceholder(listing: listing, isReady: hasListing && !isBuilding)
                    .frame(maxWidth: .infinity)
                LibraryRows(listing: listing, size: model.preferences.coverSize, pinch: pinch)
                    .equatable()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Theme.Space.section)
        }
        .scrollPosition($scroll)
        .task(id: hasListing) {
            if hasListing, router.startOffset > 0 { scroll.scrollTo(y: router.startOffset) }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.2) { viewport.follow($0, in: listing) }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > topHeight + barHeight } action: { _, value in
            withAnimation(Theme.Motion.quick) { isPastTop = value }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .scaleEffect(stretch, anchor: pinch.anchor)
        .simultaneousGesture(magnify, isEnabled: listing.kind == .albums && model.preferences.coverSize != .list)
        .refreshable {
            await model.syncNow()
            if router.browser.kind == .songs { await model.library.loadSongs(again: true) }
        }
        .overlay(alignment: .top) {
            if isPastTop {
                ListingBar(listing: listing) { changeSize(to: $0) }
                    .frame(height: barHeight)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .trailing) {
            if isPastTop, listing.stops.count > 3, listing.count > 40 {
                JumpRail(stops: listing.stops, viewport: viewport) { stop in
                    scroll.scrollTo(id: stop.row, anchor: UnitPoint(x: 0.5, y: barHeight / max(size.height, 1)))
                }
                .padding(.top, barHeight + Theme.Space.standard)
                .padding(.bottom, Theme.Space.large)
                .transition(.opacity)
            }
        }
    }

    private func show(_ fresh: Listing) {
        let isAnother = hasListing && (fresh.kind != listing.kind || fresh.filters != listing.filters || fresh.order != listing.order)
        listing = fresh
        // The covers may have changed size while the list was being made.
        listing.arrange(arrangement)
        hasListing = true
        router.browser.suggestions = fresh.suggestions
        // Something else to look at starts from its beginning, with the choices still in view.
        if isAnother, isPastTop { scroll.scrollTo(y: topHeight) }
    }

    // MARK: Size of the covers

    private func changeSize(to size: CoverSize) {
        let middle = listing.album(among: viewport.visible, x: 0.5, y: 0.5)
        change(to: size, keeping: middle, at: .center)
    }

    private func change(to size: CoverSize, keeping album: Album?, at anchor: UnitPoint) {
        withAnimation(reduceMotion ? nil : Theme.Motion.settle) {
            model.preferences.coverSize = size
            listing.arrange(arrangement(for: size))
            if isPastTop, let album, let row = listing.row(showing: album.id) {
                scroll.scrollTo(id: row, anchor: UnitPoint(x: 0.5, y: anchor.y))
            }
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.02)
            .updating($isPinching) { _, state, _ in state = true }
            .onChanged { value in
                if !pinch.isActive {
                    let anchor = value.startAnchor
                    pinch.begin(at: anchor, on: listing.album(among: viewport.visible, x: anchor.x, y: anchor.y))
                }
                let ratio = value.magnification / pinch.base
                if ratio > 1.32 || ratio < 0.76, let next = model.preferences.coverSize.zoomed(in: ratio > 1) {
                    pinch.base = value.magnification
                    change(to: next, keeping: pinch.album, at: pinch.anchor)
                    withAnimation(Theme.Motion.settle) { stretch = 1 }
                } else if !reduceMotion {
                    // The covers follow the fingers a little, and less and less where there is nothing further.
                    stretch = 1 + max(-0.09, min(0.09, (ratio - 1) * 0.28))
                }
            }
            .onEnded { _ in endPinch() }
    }

    private func endPinch() {
        guard pinch.isActive else { return }
        pinch.end()
        withAnimation(Theme.Motion.settle) { stretch = 1 }
    }
}

/// Prepares the list away from the main thread whenever something it depends on changes.
private struct ListingBuilder: View {
    let arrangement: Arrangement
    @Binding var isBuilding: Bool
    let onChange: (Listing) -> Void

    /// What the current list was made from. Coming back from a page asks again with the same values.
    @State private var built: ListingInput?

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    private struct SongsNeed: Equatable {
        var isShown: Bool
        var albums: Int
        var lastSync: Date?
        var isOffline: Bool
    }

    var body: some View {
        let browser = router.browser
        let input = model.listingInput(kind: browser.kind, filters: browser.activeFilters)
        Color.clear
            .task(id: input) {
                guard input != built else {
                    isBuilding = false
                    return
                }
                isBuilding = true
                let arrangement = arrangement
                let listing = await Task.detached(priority: .userInitiated) { Listing(input, arrangement: arrangement) }.value
                guard !Task.isCancelled else { return }
                built = input
                isBuilding = false
                onChange(listing)
            }
            .task(id: SongsNeed(isShown: browser.kind == .songs, albums: model.library.albums.count,
                                lastSync: model.preferences.lastSync, isOffline: model.isOffline)) {
                if browser.kind == .songs { await model.library.loadSongs() }
            }
            .accessibilityHidden(true)
    }
}

struct ShelfView: View {
    let row: HomeRow

    @Environment(AppModel.self) private var model

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading(row.title)
                AlbumGrid(albums: model.albums(in: row))
            }
        }
        .screenTitle(row.title)
    }
}
