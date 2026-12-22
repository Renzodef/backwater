import BackwaterKit
import SwiftUI

/// The narrow scale on the right edge. A finger on it moves through months, years or letters.
struct JumpRail: View {
    let stops: [Listing.Stop]
    let viewport: Viewport
    let onJump: (Listing.Stop) -> Void

    @State private var height: CGFloat = 0
    @State private var dragged: Int?
    @GestureState private var isDragging = false

    private static let step: CGFloat = 15

    private struct Mark: Identifiable {
        let id: Int
        let stop: Int
        let label: String?
    }

    private var marks: [Mark] {
        let slots = min(stops.count, max(2, Int(height / Self.step)))
        var last: String?
        return (0..<slots).map { slot in
            let stop = Int((Double(slot) * Double(stops.count - 1) / Double(slots - 1)).rounded())
            let label = stops[stop].title.marker
            defer { last = label }
            return Mark(id: slot, stop: stop, label: label == last ? nil : label)
        }
    }

    var body: some View {
        let marks = height > 0 ? marks : []
        let current = min(dragged ?? viewport.stop, stops.count - 1)
        let nearest = marks.min { abs($0.stop - current) < abs($1.stop - current) }?.id
        VStack(spacing: 0) {
            ForEach(marks) { mark in
                Text(verbatim: mark.label ?? (mark.id == nearest ? "●" : "·"))
                    .font(.system(size: mark.label == nil && mark.id == nearest ? 7 : 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(mark.id == nearest ? Theme.accent : mark.label == nil ? Theme.inkFaint : Theme.inkSoft)
                    .fixedSize()
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: Theme.Space.screen)
        .frame(maxHeight: min(CGFloat(stops.count) * 22, .infinity))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .contentShape(.rect.inset(by: -6))
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isDragging) { _, state, _ in state = true }
                .onChanged { value in
                    guard height > 0 else { return }
                    let fraction = max(0, min(1, value.location.y / height))
                    let stop = Int((fraction * CGFloat(stops.count - 1)).rounded())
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
                    .offset(x: -Theme.Space.section, y: height * CGFloat(dragged) / CGFloat(max(stops.count - 1, 1)) - 22)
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
}
