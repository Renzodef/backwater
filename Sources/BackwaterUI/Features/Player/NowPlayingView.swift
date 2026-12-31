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
                    cover(song)
                        .frame(maxWidth: 420)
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

    private func cover(_ song: Song) -> some View {
        PictureButton(id: song.coverArt, name: song.album ?? song.title, cornerRadius: Theme.Radius.hero) {
            ArtworkView(id: song.coverArt, size: .large, cornerRadius: Theme.Radius.hero)
        }
        .shadow(color: .black.opacity(0.35), radius: 30, y: 18)
    }

    private func open(_ route: Route?) {
        if let route { router.open(route) }
    }

    private func topBar(_ song: Song) -> some View {
        HStack {
            Button("Close", systemImage: "chevron.down") { router.isNowPlayingPresented = false }
                .buttonStyle(IconButtonStyle())
                .font(.body.weight(.semibold))
            Spacer(minLength: Theme.Space.small)
            VStack(spacing: 0) {
                if let playlist = model.playingPlaylist { source(playlist) }
                if model.player.sleepTimer != nil {
                    HStack(spacing: Theme.Space.tight) {
                        Image(systemName: "moon.zzz.fill")
                            .accessibilityLabel("Sleep timer")
                        SleepTimerStatus()
                    }
                    .font(.footnote.weight(.medium))
                    .opacity(0.85)
                }
            }
            Spacer(minLength: Theme.Space.small)
            Menu {
                Menu("Sleep timer", systemImage: "moon.zzz") { SleepTimerOptions() }
                Divider()
                SongMenuItems(song: song)
                Divider()
                RateYourMusicMenu(song: song)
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

    /// The playlist that is playing. An album needs no such line, because its name is below the title.
    private func source(_ playlist: Playlist) -> some View {
        Button { open(.playlist(playlist)) } label: {
            VStack(spacing: 2) {
                Text("Playlist")
                    .font(Theme.Typeface.eyebrow)
                    .textCase(.uppercase)
                    .tracking(1.4)
                    .opacity(0.6)
                LinkedName(name: playlist.name, isLink: true, lines: 2)
                    .font(.subheadline.weight(.medium))
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    @ViewBuilder private func panel(_ song: Song) -> some View {
        switch router.panel {
        case .artwork:
            cover(song)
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
        // The queue has the whole title at its top and needs the room for the songs that follow.
        let isTight = router.panel == .queue
        return HStack(alignment: .center, spacing: Theme.Space.medium) {
            VStack(alignment: .leading, spacing: 0) {
                Text(song.title)
                    .font(Theme.Typeface.heading)
                    .shrinksToFit(lines: isTight ? 2 : 4)
                    .padding(.bottom, Theme.Space.tight)
                link(song.album, to: song.albumRoute, lines: isTight ? 2 : 3)
                link(song.artist, to: song.artistRoute, lines: isTight ? 1 : 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            FavoriteButton(song: song, size: 44)
                .font(.title3)
        }
    }

    @ViewBuilder private func link(_ name: String?, to route: Route?, lines: Int) -> some View {
        if let name, !name.isEmpty {
            Button { open(route) } label: {
                LinkedName(name: name, isLink: route != nil, lines: lines)
                    .font(.body)
                    .opacity(0.7)
                    // Room for a finger, as there are two of them.
                    .padding(.vertical, 6)
                    .contentShape(.rect)
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            .disabled(route == nil)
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

/// A name with a small arrow when it leads to a page.
private struct LinkedName: View {
    let name: String
    let isLink: Bool
    let lines: Int

    var body: some View {
        // The arrow is part of the text, so it follows the last word also in a second line.
        let arrow = Text(Image(systemName: "chevron.right")).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
        (isLink ? Text("\(Text(verbatim: name))\u{2060} \(arrow)") : Text(verbatim: name))
            .shrinksToFit(lines: lines)
            .accessibilityLabel(Text(verbatim: name))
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
            .overlay(alignment: .bottomTrailing) {
                if lyrics.isSynced, let song = model.player.currentSong {
                    LyricsAligner(song: song)
                        .padding(.horizontal, Theme.Space.screen)
                        .padding(.bottom, Theme.Space.tight)
                }
            }
        }
    }
}

/// Moves the words of one song, for timings that were made for another recording of it.
private struct LyricsAligner: View {
    let song: Song

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let offset = model.preferences.lyricsOffset(for: song)
        let isOpen = router.isAligningLyrics
        HStack(spacing: 0) {
            if isOpen {
                step("Earlier", to: offset + 0.1)
                Button { model.setLyricsOffset(0, for: song) } label: {
                    HStack(spacing: Theme.Space.tight) {
                        Text(verbatim: Self.shift(offset))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        if offset != 0 { Image(systemName: "arrow.counterclockwise").font(.caption2.weight(.semibold)) }
                    }
                    .frame(minWidth: 72, minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle(scale: 0.96))
                .disabled(offset == 0)
                .accessibilityLabel("Original timing")
                .accessibilityValue(Text(Self.title(offset)))
                step("Later", to: offset - 0.1)
            }
            Button(isOpen ? "Done" : "Align lyrics", systemImage: isOpen ? "checkmark" : "metronome") {
                withAnimation(Theme.Motion.settle) { router.isAligningLyrics.toggle() }
            }
            .buttonStyle(IconButtonStyle())
            .foregroundStyle(offset == 0 || isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.accent))
        }
        .font(.subheadline.weight(.medium))
        .shrinksToFit()
        .chrome(in: .capsule, isInteractive: true, isOnArtwork: true)
        .animation(Theme.Motion.quick, value: offset)
        // What is moved next must not be another song by mistake.
        .onChange(of: song.id) { router.isAligningLyrics = false }
        .onDisappear { router.isAligningLyrics = false }
    }

    private func step(_ title: LocalizedStringKey, to offset: Double) -> some View {
        Button { model.setLyricsOffset(offset, for: song) } label: {
            Text(title)
                .padding(.horizontal, Theme.Space.standard)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .buttonRepeatBehavior(.enabled)
        .accessibilityValue(Text(Self.title(model.preferences.lyricsOffset(for: song))))
    }

    private static func title(_ offset: Double) -> LocalizedStringKey {
        let seconds = abs(offset).formatted(.number.precision(.fractionLength(1)))
        if offset == 0 { return "In time" }
        return offset > 0 ? "\(seconds) s earlier" : "\(seconds) s later"
    }

    /// Less than nothing means that the words come before their time.
    private static func shift(_ offset: Double) -> String {
        (offset == 0 ? 0 : -offset).formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + " s"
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
        words
            .font(.system(style, design: .serif, weight: .medium))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(opacity)
            .animation(Theme.Motion.settle, value: phase)
            .contentShape(.rect)
    }

    @ViewBuilder private var words: some View {
        if phase == .current, line.words != nil { SungLine(line: line) } else { Text(verbatim: line.text) }
    }
}
