import SwiftUI

/// How the albums are laid out for a cover size on the current screen.
struct Arrangement: Equatable, Sendable {
    var columns = 1
    /// One album per line with its name beside a small cover. A single column of large covers is something else.
    var isList = false
    /// Few large covers read better as one grid. Many small ones need the headings.
    var isDivided = true

    static let list = Arrangement(isList: true)
}

/// How large the covers are. Pinching moves from one to the next.
public enum CoverSize: String, CaseIterable, Codable, Sendable {
    case list
    case large
    case medium
    case small
    case wall

    var title: LocalizedStringKey {
        switch self {
        case .list: "List"
        case .large: "Large covers"
        case .medium: "Medium covers"
        case .small: "Small covers"
        case .wall: "Wall of covers"
        }
    }

    var showsNames: Bool { self == .large || self == .medium }
    var spacing: CGFloat {
        switch self {
        case .list, .large: Theme.Space.standard
        case .medium: 14
        case .small: Theme.Space.small
        case .wall: Theme.Space.tight
        }
    }

    func arrangement(width: CGFloat, layout: LayoutMode, needsRoom: Bool) -> Arrangement {
        Arrangement(columns: columns(width: width, layout: layout, needsRoom: needsRoom), isList: self == .list, isDivided: !showsNames)
    }

    /// Phones have a fixed number of columns. Wider windows fit as many as they can.
    func columns(width: CGFloat, layout: LayoutMode, needsRoom: Bool) -> Int {
        let ideal: CGFloat = switch self {
        case .list: .infinity
        case .large: 210
        case .medium: 150
        case .small: 104
        case .wall: 68
        }
        guard self != .list else { return 1 }
        if layout == .compact {
            let count = switch self {
            case .list: 1
            case .large: 2
            case .medium: 3
            case .small: 4
            case .wall: 6
            }
            // Sideways or on a wide phone there is room for more of the same size.
            let scaled = max(count, Int((width / 393 * CGFloat(count)).rounded()))
            return needsRoom && showsNames ? max(1, scaled - 1) : scaled
        }
        return max(2, Int((width + spacing) / ((needsRoom && showsNames ? ideal * 1.4 : ideal) + spacing)))
    }

    var artwork: ArtworkSize { self == .large || self == .medium ? .medium : .thumbnail }

    func zoomed(in isLarger: Bool) -> CoverSize? {
        let steps: [CoverSize] = [.large, .medium, .small, .wall]
        guard let index = steps.firstIndex(of: self) else { return nil }
        let next = index + (isLarger ? -1 : 1)
        return steps.indices.contains(next) ? steps[next] : nil
    }
}
