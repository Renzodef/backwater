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

/// The dots on the right edge. A finger on them moves through months, years or letters, and shows which one beside it.
struct JumpRail: View {
    let stops: [Listing.Stop]
    let viewport: Viewport
    let brake: ScrollBrake
    let move: (Listing.Stop) -> Void

    @State private var height: CGFloat = 0
    /// Where the finger is, and the stop below it.
    @State private var finger: CGFloat?
    @State private var dragged: Int?
    @GestureState private var isDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(stops: [Listing.Stop], viewport: Viewport, brake: ScrollBrake, move: @escaping (Listing.Stop) -> Void) {
        self.stops = stops
        self.viewport = viewport
        self.brake = brake
        self.move = move
    }

    /// The room of one dot, and how far to its left a finger still counts. Both are more than what can be seen.
    #if os(macOS)
    private static let step: (least: CGFloat, ideal: CGFloat) = (24, 36)
    private static let touchWidth: CGFloat = 36
    #else
    private static let step: (least: CGFloat, ideal: CGFloat) = (30, 42)
    private static let touchWidth: CGFloat = 60
    #endif

    private var scale: JumpScale { JumpScale(height: height, count: stops.count, step: Self.step.least) }

    var body: some View {
        let scale = scale
        let slots = height > 0 ? 0..<scale.slots : 0..<0
        let current = min(dragged ?? brake.goal ?? viewport.stop, stops.count - 1)
        let nearest = slots.min { abs(scale.stop(ofSlot: $0) - current) < abs(scale.stop(ofSlot: $1) - current) }
        let slotHeight = height / CGFloat(max(slots.count, 1))
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(slots, id: \.self) { slot in
                let nearness = nearness(of: (CGFloat(slot) + 0.5) * slotHeight)
                let isCurrent = slot == nearest
                Circle()
                    .fill(isCurrent ? Theme.accent : Theme.inkFaint)
                    .frame(width: isCurrent ? 16 : 10, height: isCurrent ? 16 : 10)
                    .frame(width: Theme.Space.screen)
                    .scaleEffect(1 + 0.8 * nearness, anchor: .trailing)
                    .offset(x: -32 * nearness)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: Self.touchWidth, alignment: .trailing)
        .frame(maxHeight: CGFloat(stops.count) * Self.step.ideal)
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
                    jump(to: stop)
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
                    .offset(x: -Self.touchWidth - Theme.Space.large, y: scale.position(of: dragged) - 30)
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
            if stops.indices.contains(next) { jump(to: next) }
        }
    }

    private func jump(to stop: Int) {
        brake.jump(to: stop) { move(stops[stop]) }
    }

    /// From 1 below the finger to 0 further away. The dots there grow and step out from under it.
    private func nearness(of middle: CGFloat) -> CGFloat {
        guard let finger, !reduceMotion else { return 0 }
        let distance = (middle - finger) / 38
        return exp(-distance * distance)
    }
}
