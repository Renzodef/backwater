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
    @State private var dragged: Int?
    @GestureState private var isDragging = false

    #if os(macOS)
    private static let touchWidth: CGFloat = 32
    #else
    /// A thumb needs more room than the marks take. The rest lies over the edge of the page.
    private static let touchWidth: CGFloat = 44
    #endif

    private struct Mark: Identifiable {
        let id: Int
        let stop: Int
        let label: String?
    }

    /// Letters stand closer together, so that none of the alphabet is left out.
    private var hasLetters: Bool { stops.contains { $0.title.letter != nil } }
    private var scale: JumpScale { JumpScale(height: height, count: stops.count, step: hasLetters ? 15 : 24) }

    private var marks: [Mark] {
        let scale = scale
        return (0..<scale.slots).map { slot in
            let stop = scale.stop(ofSlot: slot)
            return Mark(id: slot, stop: stop, label: stops[stop].title.letter)
        }
    }

    var body: some View {
        let marks = height > 0 ? marks : []
        let current = min(dragged ?? viewport.stop, stops.count - 1)
        let nearest = marks.min { abs($0.stop - current) < abs($1.stop - current) }?.id
        VStack(spacing: 0) {
            ForEach(marks) { mark in
                sign(mark, isCurrent: mark.id == nearest)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: Theme.Space.screen)
        .frame(width: Self.touchWidth, alignment: .trailing)
        .frame(maxHeight: min(CGFloat(stops.count) * (hasLetters ? 22 : 36), .infinity))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isDragging) { _, state, _ in state = true }
                .onChanged { value in
                    guard height > 0 else { return }
                    let stop = scale.stop(at: value.location.y)
                    guard stop != dragged else { return }
                    dragged = stop
                    onJump(stops[stop])
                }
        )
        // Also when the system takes the finger away in the middle of a drag.
        .onChange(of: isDragging) { _, value in if !value { dragged = nil } }
        .overlay(alignment: .topTrailing) {
            if let dragged, stops.indices.contains(dragged) {
                stops[dragged].title.text
                    .font(Theme.Typeface.heading)
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
                    .padding(.horizontal, Theme.Space.standard)
                    .padding(.vertical, Theme.Space.small)
                    .chrome(in: .capsule)
                    .offset(x: -Self.touchWidth - Theme.Space.small, y: scale.position(of: dragged) - 22)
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

    @ViewBuilder
    private func sign(_ mark: Mark, isCurrent: Bool) -> some View {
        if let label = mark.label {
            Text(verbatim: label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isCurrent ? Theme.accent : Theme.inkSoft)
                .fixedSize()
        } else {
            Circle()
                .fill(isCurrent ? Theme.accent : Theme.inkFaint)
                .frame(width: isCurrent ? 11 : 6, height: isCurrent ? 11 : 6)
        }
    }
}
