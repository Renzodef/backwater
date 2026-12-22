import BackwaterKit
import SwiftUI

/// The rows chosen in Customize, above the library.
struct HomeRows: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.layoutMode) private var layoutMode

    var body: some View {
        let rows = model.preferences.home.shownRows.filter { $0 == .pinned || !model.albums(in: $0).isEmpty }
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(spacing: 0) {
                if let first = rows.first {
                    RowTitle(row: first)
                } else {
                    Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(Theme.Typeface.eyebrow)
                        .textCase(.uppercase)
                        .tracking(1.4)
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: Theme.Space.standard)
                Button("Customize", systemImage: "slider.horizontal.3") { router.isCustomizePresented = true }
                if layoutMode == .compact {
                    Button("Settings", systemImage: "gearshape") { router.isSettingsPresented = true }
                }
            }
            .buttonStyle(IconButtonStyle())
            .font(.title3)
            .foregroundStyle(Theme.inkSoft)
            .padding(.leading, Theme.Space.screen)
            .padding(.trailing, Theme.Space.small)
            if model.isOffline {
                OfflineNote().padding(.bottom, Theme.Space.small)
            }
            ForEach(rows, id: \.self) { row in
                VStack(alignment: .leading, spacing: Theme.Space.medium) {
                    if row != rows.first {
                        RowTitle(row: row).padding(.horizontal, Theme.Space.screen)
                    }
                    if row == .pinned {
                        PinsRow()
                    } else {
                        CoversRow(albums: model.albums(in: row))
                    }
                }
                .padding(.bottom, row == rows.last ? 0 : Theme.Space.tight)
            }
        }
        .animation(Theme.Motion.settle, value: rows)
        .animation(Theme.Motion.settle, value: model.isOffline)
    }
}

private struct RowTitle: View {
    let row: HomeRow

    var body: some View {
        if row == .pinned {
            Eyebrow(row.title).accessibilityAddTraits(.isHeader)
        } else {
            NavigationLink(value: Route.shelf(row)) {
                HStack(spacing: Theme.Space.tight) {
                    Eyebrow(row.title)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 32)
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle())
            .accessibilityAddTraits(.isHeader)
        }
    }
}

private struct PinsRow: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let pins = model.pinnedRoutes
        if pins.isEmpty {
            Text(model.isOffline && !model.preferences.home.pins.isEmpty
                ? "What you pinned is not on this device." : "Hold an album, an artist or a playlist, then choose Pin.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .padding(.horizontal, Theme.Space.screen)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(pins, id: \.pin.id) { item in
                        Button { router.open(item.route) } label: { PinTile(pin: item.pin) }
                            .buttonStyle(PressableStyle())
                            .contextMenu { PinMenu(route: item.route) }
                    }
                }
                .padding(.horizontal, Theme.Space.screen)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .animation(Theme.Motion.settle, value: pins.map(\.pin.id))
        }
    }
}

private struct PinTile: View {
    let pin: Pin

    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 76

    var body: some View {
        VStack(spacing: 7) {
            ArtworkView(id: pin.coverArt, size: .medium, cornerRadius: pin.kind == .playlist ? 20 : Theme.Radius.artwork, isCircle: pin.kind == .artist)
                .frame(width: min(side, 112), height: min(side, 112))
            Text(verbatim: pin.name)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(1)
        }
        .frame(width: min(side, 112) + 2)
        .contentShape(.rect)
    }
}

private struct PinMenu: View {
    let route: Route

    @Environment(AppModel.self) private var model

    var body: some View {
        switch route {
        case .album(let album):
            AlbumMenuItems(album: album)
        case .artist(let artist):
            ArtistMenuItems(artist: artist)
        case .playlist(let playlist):
            Button("Play", systemImage: "play") { Task { await model.play(playlist: playlist) } }
            Button("Shuffle", systemImage: "shuffle") { Task { await model.play(playlist: playlist, shuffled: true) } }
            PinButton(pin: Pin(playlist))
        case .shelf:
            EmptyView()
        }
    }
}

struct PinButton: View {
    let pin: Pin
    /// Outside a menu the symbol shows the state instead of what a tap would do.
    var showsState = false

    @Environment(AppModel.self) private var model

    var body: some View {
        let isPinned = model.preferences.home.isPinned(pin)
        Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? (showsState ? "pin.fill" : "pin.slash") : "pin") {
            model.preferences.home.toggle(pin)
        }
    }
}

private struct CoversRow: View {
    let albums: [Album]

    @Environment(Router.self) private var router
    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 104

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(albums) { album in
                    AlbumTile(album: album, showsName: true) { router.open(.album(album)) }
                        .frame(width: min(side, 150))
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, Theme.Space.screen)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .scrollTargetBehavior(.viewAligned)
    }
}

struct OfflineNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Theme.Space.medium) {
            Image(systemName: model.preferences.offlineMode ? "airplane" : "wifi.slash")
                .foregroundStyle(Theme.inkSoft)
            Text(model.preferences.offlineMode ? "Offline mode is on. Showing downloads only." : "Server unreachable. Showing downloads only.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.standard)
        .background(Theme.raised, in: .rect(cornerRadius: Theme.Radius.card))
        .padding(.horizontal, Theme.Space.screen)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Parts of the library

struct KindPivot: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var scroll = ScrollPosition(idType: LibraryKind.self)

    var body: some View {
        let selected = router.browser.kind
        ScrollView(.horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.screen) {
                ForEach(model.preferences.home.shownKinds, id: \.self) { kind in
                    Button {
                        router.show(kind)
                    } label: {
                        Text(kind.title)
                            .font(Theme.Typeface.display)
                            .foregroundStyle(kind == selected ? Theme.ink : contrast == .increased ? Theme.inkSoft : Theme.inkFaint)
                            .fixedSize()
                            .frame(minHeight: 48)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle(scale: 0.98))
                    .accessibilityAddTraits(kind == selected ? [.isSelected] : [])
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, Theme.Space.screen)
        }
        .scrollPosition($scroll, anchor: .center)
        .scrollIndicators(.hidden)
        .animation(Theme.Motion.quick, value: selected)
        .onAppear { scroll.scrollTo(id: selected, anchor: .center) }
        .onChange(of: selected) { _, kind in
            withAnimation(Theme.Motion.settle) { scroll.scrollTo(id: kind, anchor: .center) }
        }
    }
}

/// How many, in which order, and one tap for those who do not want to choose.
struct ListingControls: View {
    let listing: Listing
    let onSize: (CoverSize) -> Void

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlaylistEditor.self) private var editor

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(spacing: Theme.Space.standard) {
                ListingMenu(listing: listing, onSize: onSize) {
                    HStack(spacing: 6) {
                        summary
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSoft)
                    .frame(minHeight: 40)
                    .contentShape(.rect)
                }
                Spacer(minLength: 0)
                if listing.kind == .playlists, !model.isOffline {
                    Button("New playlist", systemImage: "plus") { editor.create() }
                        .buttonStyle(IconButtonStyle(size: 40))
                        .foregroundStyle(Theme.inkSoft)
                }
                SurpriseButton(listing: listing)
            }
            .padding(.horizontal, Theme.Space.screen)
            ActiveFilters()
            DownloadsStatus()
            if listing.kind == .songs, !listing.filters.isEmpty, listing.count > 0 {
                HStack(spacing: Theme.Space.medium) {
                    Button("Play", systemImage: "play.fill") { model.play(songs: Array(listing.songs.prefix(AppModel.longestQueue))) }
                        .buttonStyle(CapsuleActionStyle(.filled))
                    Button("Shuffle", systemImage: "shuffle") { Task { await model.surprise(from: listing) } }
                        .buttonStyle(CapsuleActionStyle(.outlined))
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, Theme.Space.screen)
            }
        }
    }

    private var summary: Text {
        let count = Text(listing.count, format: .number)
        guard let order = model.orderTitle(for: listing.kind) else { return count }
        return Text("\(count), \(Text(order))")
    }
}

struct SurpriseButton: View {
    let listing: Listing
    /// Very large text leaves no room for the words next to a title.
    var isCompact = false
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false
    @State private var choices = 0

    var body: some View {
        Button {
            guard !isChoosing else { return }
            isChoosing = true
            choices += 1
            Task {
                await model.surprise(from: listing)
                isChoosing = false
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "dice").symbolEffect(.bounce, value: choices)
                if !isCompact { Text("Surprise me").lineLimit(1) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(minWidth: 40, minHeight: 40, alignment: .trailing)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .disabled(listing.count == 0)
        .opacity(listing.count == 0 ? 0.4 : 1)
        .sensoryFeedback(.impact(weight: .light), trigger: choices)
        .accessibilityLabel("Surprise me")
        .accessibilityHint(hint)
    }

    private var hint: LocalizedStringKey {
        switch listing.kind {
        case .albums: "Plays a random album"
        case .artists: "Plays a random artist"
        case .songs: "Plays these songs in random order"
        case .playlists: "Plays a random playlist"
        }
    }
}

/// Stays on top once the large titles have scrolled away.
struct ListingBar: View {
    let listing: Listing
    let onSize: (CoverSize) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let browser = router.browser
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.medium) {
            Menu {
                Picker("Library", selection: Binding { browser.kind } set: { router.show($0) }) {
                    ForEach(model.preferences.home.shownKinds, id: \.self) { kind in
                        Label(kind.title, systemImage: kind.symbol).tag(kind)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(browser.kind.title)
                    .font(Theme.Typeface.heading)
                    .foregroundStyle(Theme.ink)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .lineLimit(1)
            .layoutPriority(1)
            ListingMenu(listing: listing, onSize: onSize) {
                Group {
                    if let order = model.orderTitle(for: listing.kind) { Text(order) } else { Text(listing.count, format: .number) }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(1)
                .contentShape(.rect)
            }
            Spacer(minLength: 0)
            SurpriseButton(listing: listing, isCompact: typeSize.isAccessibilitySize)
        }
        .padding(.horizontal, Theme.Space.screen)
        .frame(maxHeight: .infinity)
        .background {
            Rectangle().fill(Theme.background)
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                .padding(.bottom, -Theme.Space.small)
                .ignoresSafeArea(edges: .top)
        }
    }
}

// MARK: Filters

struct FilterChip: View {
    let filter: LibraryFilter
    let isOn: Bool
    var isRemovable = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                filter.title
                if isRemovable {
                    Image(systemName: "xmark").font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(isOn ? Theme.background : Theme.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 13)
            .frame(minHeight: 36)
            .background(isOn ? Theme.ink : Theme.raised, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityHint(isRemovable ? Text("Removes this filter") : Text(verbatim: ""))
    }
}

/// The filters in use, each with a way to take it off.
struct ActiveFilters: View {
    /// Search looks through everything, so there also a filter counts that means nothing to the part of the library behind it.
    var isForSearch = false

    @Environment(Router.self) private var router

    var body: some View {
        let browser = router.browser
        let filters = (isForSearch ? browser.filters : browser.activeFilters).sorted { $0.order < $1.order }
        if !filters.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.small) {
                    ForEach(filters, id: \.self) { filter in
                        FilterChip(filter: filter, isOn: true, isRemovable: true) { router.toggle(filter) }
                    }
                }
                .padding(.horizontal, Theme.Space.screen)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// Every filter with something to show, the chosen ones first.
struct FilterStrip: View {
    @Environment(Router.self) private var router

    var body: some View {
        let browser = router.browser
        let chosen = browser.filters.sorted { $0.order < $1.order }
        let others = browser.suggestions.filter { !browser.filters.contains($0) }
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.small) {
                ForEach(chosen + others, id: \.self) { filter in
                    FilterChip(filter: filter, isOn: browser.filters.contains(filter)) { router.toggle(filter) }
                }
            }
            .padding(.horizontal, Theme.Space.standard)
        }
        .scrollIndicators(.hidden)
        .animation(Theme.Motion.quick, value: browser.filters)
    }
}

struct ListingMenu<Label: View>: View {
    let listing: Listing
    let onSize: (CoverSize) -> Void
    @ViewBuilder let label: Label

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var preferences = model.preferences
        let browser = router.browser
        Menu {
            switch browser.kind {
            case .albums: SortPickers(choice: $preferences.albumSort, title: \.title, defaultAscending: \.defaultAscending)
            case .artists: SortPickers(choice: $preferences.artistSort, title: \.title, defaultAscending: \.defaultAscending)
            case .songs: SortPickers(choice: $preferences.songSort, title: \.title, defaultAscending: \.defaultAscending)
            case .playlists: EmptyView()
            }
            Menu("Filters", systemImage: "line.3.horizontal.decrease") {
                let filters = browser.suggestions + browser.filters.filter { !browser.suggestions.contains($0) }
                ForEach(filters.filter { $0.applies(to: browser.kind) }, id: \.self) { filter in
                    Toggle(isOn: Binding { browser.filters.contains(filter) } set: { _ in router.toggle(filter) }) { filter.title }
                }
                if !browser.activeFilters.isEmpty {
                    Divider()
                    Button("Clear filters", systemImage: "xmark") { router.clearFilters() }
                }
            }
            if browser.kind == .albums {
                Picker("Cover size", systemImage: "square.grid.2x2", selection: Binding { preferences.coverSize } set: { onSize($0) }) {
                    ForEach(CoverSize.allCases, id: \.self) { size in Text(size.title).tag(size) }
                }
                .pickerStyle(.menu)
            }
        } label: {
            label
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityHint("Order, filters and cover size")
    }
}

struct SortPickers<Key: Hashable & CaseIterable & Codable & Sendable>: View where Key.AllCases: RandomAccessCollection {
    @Binding var choice: SortChoice<Key>
    let title: (Key) -> LocalizedStringKey
    let defaultAscending: (Key) -> Bool

    var body: some View {
        Picker("Sort by", selection: Binding(get: { choice.key }, set: { choice = SortChoice(key: $0, ascending: defaultAscending($0)) })) {
            ForEach(Array(Key.allCases), id: \.self) { key in
                Text(title(key)).tag(key)
            }
        }
        .pickerStyle(.inline)
        Picker("Order", selection: $choice.ascending) {
            Text("Ascending").tag(true)
            Text("Descending").tag(false)
        }
        .pickerStyle(.inline)
    }
}
