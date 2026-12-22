import AVKit
import BackwaterKit
import SwiftUI

struct PlayPauseButton: View {
    var font: Font = .title
    var frame: CGFloat = 44

    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.player.togglePlayPause()
        } label: {
            Image(systemName: model.player.isPlaying ? "pause.fill" : "play.fill")
                .font(font)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(IconButtonStyle(size: frame))
        .accessibilityLabel(model.player.isPlaying ? "Pause" : "Play")
    }
}

struct FavoriteButton: View {
    let song: Song
    var size: CGFloat = 40

    @Environment(AppModel.self) private var model

    var body: some View {
        let isStarred = model.library.starredSongs.contains(song.id)
        Button {
            model.library.toggleStar(song: song)
        } label: {
            Image(systemName: isStarred ? "heart.fill" : "heart")
                .foregroundStyle(isStarred ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                .symbolEffect(.bounce, value: isStarred)
        }
        .buttonStyle(IconButtonStyle(size: size))
        .accessibilityLabel(isStarred ? "Remove from favorites" : "Add to favorites")
    }
}

struct Scrubber: View {
    let clock: PlaybackClock
    var showsTimes = true
    let onSeek: (TimeInterval) -> Void

    @State private var dragProgress: Double?

    init(clock: PlaybackClock, showsTimes: Bool = true, onSeek: @escaping (TimeInterval) -> Void) {
        self.clock = clock
        self.showsTimes = showsTimes
        self.onSeek = onSeek
    }

    var body: some View {
        let progress = dragProgress ?? clock.progress
        let position = progress * clock.duration
        VStack(spacing: Theme.Space.tight) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.18))
                    Capsule().fill(.primary)
                        .frame(width: max(0, proxy.size.width * progress))
                }
                .frame(height: dragProgress == nil ? 3 : 7)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard proxy.size.width > 0 else { return }
                            dragProgress = min(max(value.location.x / proxy.size.width, 0), 1)
                        }
                        .onEnded { _ in
                            if let dragProgress { onSeek(dragProgress * clock.duration) }
                            dragProgress = nil
                        }
                )
            }
            .frame(minHeight: 14, maxHeight: 24)
            .animation(Theme.Motion.quick, value: dragProgress == nil)
            if showsTimes {
                HStack {
                    Text(verbatim: Formatting.duration(position))
                    Spacer()
                    Text(verbatim: "-" + Formatting.duration(max(0, clock.duration - position)))
                }
                .font(.caption.monospacedDigit())
                .opacity(0.6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue(Text(verbatim: Formatting.duration(position)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(min(clock.duration, clock.time + 10))
            case .decrement: onSeek(max(0, clock.time - 10))
            @unknown default: break
            }
        }
    }
}

struct TransportControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        HStack(spacing: 0) {
            Button("Shuffle", systemImage: "shuffle") { player.toggleShuffle() }
                .buttonStyle(IconButtonStyle())
                .font(.body.weight(.medium))
                .foregroundStyle(player.queue.isShuffled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                .accessibilityValue(player.queue.isShuffled ? "On" : "Off")
            Spacer(minLength: 0)
            Button("Previous", systemImage: "backward.fill") { player.previous() }
                .buttonStyle(IconButtonStyle(size: 56))
                .font(.title2)
            Spacer(minLength: 0)
            PlayPauseButton(font: .largeTitle, frame: 76)
                .chrome(in: .circle, isInteractive: true, isOnArtwork: true)
            Spacer(minLength: 0)
            Button("Next", systemImage: "forward.fill") { player.next() }
                .buttonStyle(IconButtonStyle(size: 56))
                .font(.title2)
            Spacer(minLength: 0)
            Button("Repeat", systemImage: player.queue.repeatMode == .one ? "repeat.1" : "repeat") { player.cycleRepeat() }
                .buttonStyle(IconButtonStyle())
                .font(.body.weight(.medium))
                .foregroundStyle(player.queue.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accent))
                .accessibilityValue(repeatValue(player.queue.repeatMode))
        }
    }

    private func repeatValue(_ mode: RepeatMode) -> LocalizedStringKey {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }
}

#if os(iOS)
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.6)
        view.activeTintColor = UIColor(Theme.accent.dark)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
#else
struct RoutePicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        view.setRoutePickerButtonColor(NSColor.white.withAlphaComponent(0.6), for: .normal)
        view.setRoutePickerButtonColor(NSColor(Theme.accent.dark), for: .active)
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}
#endif
