import BackwaterKit
import SwiftUI

public struct NowPlayingView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    public init() {}

    public var body: some View {
        let player = model.player
        ZStack {
            AmbientBackdrop(palette: player.artwork?.palette ?? .neutral, animated: player.isPlaying)
            if let song = player.currentSong {
                GeometryReader { proxy in
                    if proxy.size.width > 760, proxy.size.width > proxy.size.height {
                        wide(song)
                    } else {
                        tall(song)
                    }
                }
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "music.note",
                                       description: Text("Pick an album and it will show up here."))
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onChange(of: player.currentSong == nil) { _, isEmpty in
            if isEmpty { router.isNowPlayingPresented = false }
        }
    }

    private func tall(_ song: Song) -> some View {
        VStack(spacing: 0) {
            topBar(song)
            panel(song)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: Theme.Space.large) {
                titleRow(song)
                Scrubber(clock: model.player.clock) { model.player.seek(to: $0) }
                TransportControls()
                bottomRow
            }
            .padding(.horizontal, 28)
            .padding(.bottom, Theme.Space.medium)
        }
    }

    private func wide(_ song: Song) -> some View {
        VStack(spacing: 0) {
            topBar(song)
            HStack(spacing: 0) {
                VStack(spacing: Theme.Space.large) {
                    ArtworkView(id: song.coverArt, size: .large, cornerRadius: Theme.Radius.hero)
                        .frame(maxWidth: 420)
                        .shadow(color: .black.opacity(0.35), radius: 30, y: 18)
                    titleRow(song)
                    Scrubber(clock: model.player.clock) { model.player.seek(to: $0) }
                    TransportControls()
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 44)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 0) {
                    HStack(spacing: Theme.Space.large) {
                        PanelToggle(title: "Lyrics", panel: .lyrics, fallback: .queue)
                        PanelToggle(title: "Queue", panel: .queue, fallback: .lyrics)
                        Spacer()
                        RoutePicker().frame(width: 44, height: 44)
                    }
                    .padding(.horizontal, 28)
                    if router.panel == .queue {
                        QueuePanel()
                    } else {
                        LyricsPanel()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.bottom, Theme.Space.large)
        }
    }

    private func topBar(_ song: Song) -> some View {
        HStack {
            Button("Close", systemImage: "chevron.down") { router.isNowPlayingPresented = false }
                .buttonStyle(IconButtonStyle())
                .font(.body.weight(.semibold))
            Spacer()
            VStack(spacing: 2) {
                Group {
                    if model.player.sleepTimer == nil {
                        Text("Playing from")
                            .textCase(.uppercase)
                            .tracking(1.4)
                    } else {
                        HStack(spacing: Theme.Space.tight) {
                            Image(systemName: "moon.zzz.fill")
                                .accessibilityLabel("Sleep timer")
                            SleepTimerStatus()
                        }
                    }
                }
                .font(.caption2.weight(.semibold))
                .opacity(model.player.sleepTimer == nil ? 0.55 : 0.85)
                Text(verbatim: song.album ?? "")
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Menu {
                Menu("Sleep timer", systemImage: "moon.zzz") { SleepTimerOptions() }
                Divider()
                SongMenuItems(song: song)
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .buttonStyle(IconButtonStyle())
            .menuIndicator(.hidden)
            .font(.body.weight(.semibold))
        }
        .padding(.horizontal, Theme.Space.medium)
        .padding(.top, Theme.Space.small)
    }

    @ViewBuilder private func panel(_ song: Song) -> some View {
        switch router.panel {
        case .artwork:
            ArtworkView(id: song.coverArt, size: .large, cornerRadius: Theme.Radius.hero)
                .shadow(color: .black.opacity(0.35), radius: 30, y: 18)
                .padding(.horizontal, 28)
                .padding(.vertical, Theme.Space.large)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        case .lyrics:
            LyricsPanel()
                .transition(.opacity)
        case .queue:
            QueuePanel()
                .transition(.opacity)
        }
    }

    private func titleRow(_ song: Song) -> some View {
        HStack(alignment: .center, spacing: Theme.Space.medium) {
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                Text(song.title)
                    .font(Theme.Typeface.heading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Button {
                    guard let artistID = song.artistId else { return }
                    router.open(.artist(Artist(id: artistID, name: song.artist ?? "")))
                } label: {
                    Text(song.artist ?? "")
                        .font(.body)
                        .opacity(0.7)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(song.artistId == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            FavoriteButton(song: song, size: 44)
                .font(.title3)
        }
    }

    private var bottomRow: some View {
        HStack {
            PanelToggle(title: "Lyrics", panel: .lyrics, fallback: .artwork)
            Spacer()
            RoutePicker().frame(width: 44, height: 44)
            Spacer()
            PanelToggle(title: "Queue", panel: .queue, fallback: .artwork)
        }
    }
}

private struct PanelToggle: View {
    let title: LocalizedStringKey
    let panel: NowPlayingPanel
    let fallback: NowPlayingPanel

    @Environment(Router.self) private var router

    var body: some View {
        let isOn = router.panel == panel
        Button {
            withAnimation(Theme.Motion.settle) { router.panel = isOn ? fallback : panel }
        } label: {
            VStack(spacing: 5) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(1.6)
                    .opacity(isOn ? 1 : 0.55)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 4, height: 4)
                    .opacity(isOn ? 1 : 0)
            }
            .frame(minWidth: 72, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

struct LyricsPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.player.lyricsState {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .missing:
            ContentUnavailableView("No lyrics", systemImage: "text.quote",
                                   description: Text("Your server has no lyrics for this song."))
        case .loaded(let lyrics):
            LyricsScroll(lyrics: lyrics, currentIndex: model.player.lyricIndex, size: model.preferences.lyricsSize) {
                model.player.seek(toLyric: $0)
            }
        }
    }
}

struct LyricsScroll: View {
    let lyrics: Lyrics
    let currentIndex: Int?
    let size: LyricsSize
    let onSeek: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(lyrics.lines) { line in
                        LyricLineView(line: line, phase: phase(of: line), isSynced: lyrics.isSynced, size: size, onSeek: onSeek)
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 72)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .mask(
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.14),
                    .init(color: .black, location: 0.82),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            )
            .onChange(of: currentIndex, initial: true) { _, index in
                guard lyrics.isSynced, let index, lyrics.lines.indices.contains(index) else { return }
                withAnimation(reduceMotion ? nil : Theme.Motion.settle) {
                    proxy.scrollTo(lyrics.lines[index].id, anchor: UnitPoint(x: 0.5, y: 0.32))
                }
            }
        }
    }

    private func phase(of line: LyricLine) -> LyricLineView.Phase {
        guard lyrics.isSynced else { return .plain }
        guard let currentIndex, lyrics.lines.indices.contains(currentIndex) else { return .upcoming }
        let current = lyrics.lines[currentIndex].id
        if line.id == current { return .current }
        return line.id < current ? .past : .upcoming
    }
}

struct LyricLineView: View {
    enum Phase {
        case plain
        case past
        case current
        case upcoming
    }

    let line: LyricLine
    let phase: Phase
    let isSynced: Bool
    let size: LyricsSize
    let onSeek: (TimeInterval) -> Void

    private var style: Font.TextStyle {
        switch size {
        case .small: isSynced ? .title3 : .body
        case .standard: isSynced ? .title2 : .title3
        case .large: isSynced ? .title : .title2
        case .extraLarge: isSynced ? .largeTitle : .title
        }
    }

    private var opacity: Double {
        switch phase {
        case .plain: 0.92
        case .current: 1
        case .past: 0.42
        case .upcoming: 0.3
        }
    }

    var body: some View {
        if line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            Color.clear
                .frame(height: 10)
                .accessibilityHidden(true)
        } else if isSynced, let start = line.start {
            Button {
                onSeek(start)
            } label: {
                text
            }
            .buttonStyle(PressableStyle(scale: 0.99))
        } else {
            text
        }
    }

    private var text: some View {
        Text(verbatim: line.text)
            .font(.system(style, design: .serif, weight: .medium))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(opacity)
            .animation(Theme.Motion.settle, value: phase)
            .contentShape(.rect)
    }
}

struct QueuePanel: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @State private var editMode = EditMode.inactive
    #endif

    init() {}

    var body: some View {
        let player = model.player
        List {
            if let current = player.current {
                header("Now playing")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                QueueRow(item: current, isCurrent: true) {}
            }
            HStack {
                header("Up next")
                Spacer()
                if !player.queue.upNext.isEmpty {
                    #if os(iOS)
                    Button(editMode == .active ? "Done" : "Edit") {
                        withAnimation { editMode = editMode == .active ? .inactive : .active }
                    }
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.semibold))
                    .padding(.trailing, Theme.Space.medium)
                    #endif
                    Button("Clear") { player.clearUpNext() }
                        .buttonStyle(.plain)
                        .font(.footnote.weight(.semibold))
                }
            }
            .frame(minHeight: 44)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            ForEach(player.queue.upNext) { item in
                QueueRow(item: item, isCurrent: false) { player.jump(to: item.id) }
            }
            .onMove { player.moveUpNext(fromOffsets: $0, toOffset: $1) }
            .onDelete { offsets in
                let ids = offsets.map { player.queue.upNext[$0].id }
                ids.forEach { player.remove($0) }
            }
            if player.queue.upNext.isEmpty {
                Text("Nothing queued. Use “Play next” on any song.")
                    .font(.subheadline)
                    .opacity(0.6)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        #if os(iOS)
        .environment(\.editMode, $editMode)
        #endif
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(Theme.Typeface.eyebrow)
            .textCase(.uppercase)
            .tracking(1.4)
            .opacity(0.6)
    }
}

private struct QueueRow: View {
    let item: QueueItem
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.medium) {
                ArtworkView(id: item.song.coverArt, size: .thumbnail, cornerRadius: 4)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.song.title)
                        .font(.body)
                        .foregroundStyle(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    Text(item.song.artist ?? "")
                        .font(.subheadline)
                        .opacity(0.6)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.Space.small)
                if let duration = item.song.duration {
                    Text(verbatim: Formatting.duration(duration))
                        .font(Theme.Typeface.numeric)
                        .opacity(0.6)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(.white.opacity(0.12))
    }
}
