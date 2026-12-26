import SwiftUI

/// Stops a page before a jump. While a page still runs on from a swipe, iOS goes on moving it and the jump is lost.
/// A page that cannot be scrolled for a moment comes to rest at once, and then the jump counts.
@MainActor
@Observable
final class ScrollBrake {
    /// While this is true the page must not scroll.
    private(set) var isOn = false
    /// Whether a finger or its swipe moves the page.
    var isRunning = false
    @ObservationIgnored private var next: (@MainActor () -> Void)?

    /// Of several jumps in a row only the last one counts, so that the page is never behind the finger.
    func jump(_ move: @escaping @MainActor () -> Void) {
        guard isRunning || isOn else { return move() }
        next = move
        guard !isOn else { return }
        isOn = true
        Task {
            // Long enough for the page to be drawn without its run.
            try? await Task.sleep(for: .milliseconds(50))
            while let move = next {
                next = nil
                move()
                try? await Task.sleep(for: .milliseconds(50))
            }
            isOn = false
            // A page that was stopped like this does not always say that it rests.
            isRunning = false
        }
    }
}
