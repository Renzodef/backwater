import BackwaterKit
import SwiftUI

/// Where the marks of the scale are, and which stop belongs to a place on it.
struct JumpScale: Equatable {
    let height: CGFloat
    let count: Int
    /// The least room for one mark.
    let step: CGFloat

    /// How many marks fit. With more stops than that, a mark stands for the nearest one.
    var slots: Int { min(count, max(2, Int(height / step))) }

    private var slotHeight: CGFloat { height / CGFloat(max(slots, 1)) }

    func stop(ofSlot slot: Int) -> Int {
        guard slots > 1 else { return 0 }
        return Int((Double(slot) * Double(count - 1) / Double(slots - 1)).rounded())
    }

    /// The middle of a mark leads to its own stop, and the ends of the scale to the first and the last.
    func stop(at y: CGFloat) -> Int {
        guard count > 1, height > slotHeight else { return 0 }
        let fraction = (y - slotHeight / 2) / (height - slotHeight)
        return Int((max(0, min(1, fraction)) * CGFloat(count - 1)).rounded())
    }

    func position(of stop: Int) -> CGFloat {
        guard count > 1 else { return height / 2 }
        return slotHeight / 2 + (height - slotHeight) * CGFloat(stop) / CGFloat(count - 1)
    }
}

/// The scale on the right edge. A finger on it moves through months, years or letters.
struct JumpRail: View {
    let stops: [Listing.Stop]
    let viewport: Viewport
    let onJump: (Listing.Stop) -> Void

    @State private var height: CGFloat = 0
    /// Where the finger is, and the stop below it.
    @State private var finger: CGFloat?
    @State private var dragged: Int?
    @GestureState private var isDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(stops: [Listing.Stop], viewport: Viewport, onJump: @escaping (Listing.Stop) -> Void) {
        self.stops = stops
        self.viewport = viewport
        self.onJump = onJump
    }

    private struct Mark: Identifiable {
        let id: Int
        let stop: Int
        let label: String?
    }

    /// How much room the marks take. A thumb needs more than what can be seen, so the rest lies over the edge of the page.
    private struct Measures {
        let least: CGFloat
        let ideal: CGFloat
        let touchWidth: CGFloat
    }

    private enum Style {
        case dots, letters, years
    }

    private var style: Style {
        for stop in stops {
            if case .letter = stop.title { return .letters }
            if case .year = stop.title { return .years }
        }
        return .dots
    }

    private var measures: Measures {
        #if os(macOS)
        switch style {
        case .dots: Measures(least: 24, ideal: 36, touchWidth: 32)
        case .letters: Measures(least: 15, ideal: 30, touchWidth: 40)
        case .years: Measures(least: 22, ideal: 34, touchWidth: 48)
        }
        #else
        switch style {
        case .dots: Measures(least: 24, ideal: 36, touchWidth: 44)
        // Close together on a small phone, so that none of the alphabet is left out.
        case .letters: Measures(least: 15, ideal: 36, touchWidth: 60)
        case .years: Measures(least: 26, ideal: 38, touchWidth: 60)
        }
        #endif
    }

    private var scale: JumpScale { JumpScale(height: height, count: stops.count, step: measures.least) }

    private var marks: [Mark] {
        let scale = scale
        return (0..<scale.slots).map { slot in
            let stop = scale.stop(ofSlot: slot)
            return Mark(id: slot, stop: stop, label: stops[stop].title.mark)
        }
    }

    var body: some View {
        let marks = height > 0 ? marks : []
        let current = min(dragged ?? viewport.stop, stops.count - 1)
        let nearest = marks.min { abs($0.stop - current) < abs($1.stop - current) }?.id
        let slotHeight = height / CGFloat(max(marks.count, 1))
        let touchWidth = measures.touchWidth
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(marks) { mark in
                let nearness = nearness(of: (CGFloat(mark.id) + 0.5) * slotHeight)
                sign(mark, isCurrent: mark.id == nearest, height: slotHeight)
                    .scaleEffect(1 + 0.8 * nearness, anchor: .trailing)
                    .offset(x: -32 * nearness)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: touchWidth, alignment: .trailing)
        .frame(maxHeight: CGFloat(stops.count) * measures.ideal)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isDragging) { _, state, _ in state = true }
                .onChanged { value in
                    guard height > 0 else { return }
                    withAnimation(Theme.Motion.quick) { finger = value.location.y }
                    let stop = scale.stop(at: value.location.y)
                    guard stop != dragged else { return }
                    dragged = stop
                    onJump(stops[stop])
                }
        )
        // Also when the system takes the finger away in the middle of a drag.
        .onChange(of: isDragging) { _, value in
            guard !value else { return }
            dragged = nil
            withAnimation(Theme.Motion.settle) { finger = nil }
        }
        .overlay(alignment: .topTrailing) {
            if let dragged, stops.indices.contains(dragged) {
                stops[dragged].title.text
                    .font(Theme.Typeface.display)
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
                    .padding(.horizontal, Theme.Space.large)
                    .padding(.vertical, Theme.Space.medium)
                    .chrome(in: .capsule)
                    .offset(x: -touchWidth - Theme.Space.large, y: scale.position(of: dragged) - 30)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.quick, value: dragged == nil)
        .sensoryFeedback(.selection, trigger: dragged) { _, new in new != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Jump to")
        .accessibilityValue(stops[current].title.text)
        .accessibilityAdjustableAction { direction in
            let next = direction == .increment ? current + 1 : current - 1
            if stops.indices.contains(next) { onJump(stops[next]) }
        }
    }

    /// From 1 below the finger to 0 further away. The marks there grow and step out from under it.
    private func nearness(of middle: CGFloat) -> CGFloat {
        guard let finger, !reduceMotion else { return 0 }
        let distance = (middle - finger) / 38
        return exp(-distance * distance)
    }

    @ViewBuilder
    private func sign(_ mark: Mark, isCurrent: Bool, height: CGFloat) -> some View {
        switch (style, mark.label) {
        case (.years, let year?):
            Text(verbatim: year)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(isCurrent ? Theme.accent : Theme.ink)
                .fixedSize()
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                // Wider than the margin of the page, so it also has to be readable above a cover.
                .background(Theme.background.opacity(0.9), in: .capsule)
                .padding(.trailing, 2)
        case (_, let letter?):
            Text(verbatim: letter)
                .font(.system(size: min(21, max(13, height * 0.95)), weight: .semibold))
                .foregroundStyle(isCurrent ? Theme.accent : Theme.ink)
                .fixedSize()
                // The widest letters take a little more than the margin of the page.
                .frame(minWidth: Theme.Space.screen)
        case (_, nil):
            Circle()
                .fill(isCurrent ? Theme.accent : Theme.inkFaint)
                .frame(width: isCurrent ? 11 : 6, height: isCurrent ? 11 : 6)
                .frame(width: Theme.Space.screen)
        }
    }
}
