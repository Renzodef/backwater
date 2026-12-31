import BackwaterKit
import Observation

/// What is ticked in one list of albums, artists or songs. Every page with such a list has its own,
/// and `Router.selection` is the one in use.
@MainActor
@Observable
final class Selection {
    enum Items: Equatable {
        case albums([Album])
        case artists([Artist])
        case songs([Song])

        var ids: [String] {
            switch self {
            case .albums(let albums): albums.map(\.id)
            case .artists(let artists): artists.map(\.id)
            case .songs(let songs): songs.map(\.id)
            }
        }

        var isEmpty: Bool {
            switch self {
            case .albums(let albums): albums.isEmpty
            case .artists(let artists): artists.isEmpty
            case .songs(let songs): songs.isEmpty
            }
        }

        func filter(_ isIncluded: (String) -> Bool) -> Items {
            switch self {
            case .albums(let albums): .albums(albums.filter { isIncluded($0.id) })
            case .artists(let artists): .artists(artists.filter { isIncluded($0.id) })
            case .songs(let songs): .songs(songs.filter { isIncluded($0.id) })
            }
        }
    }

    /// Everything on the page that can be ticked, in the order of the page.
    private(set) var items: Items
    private(set) var isActive = false
    private var ticked: Set<String> = []
    @ObservationIgnored private var offered: Set<String> = []
    /// Takes songs out of the playlist they are listed in. Nil where that is not possible.
    @ObservationIgnored var takeOut: (([Song]) -> Void)?

    init(_ items: Items = .albums([])) {
        self.items = items
    }

    /// What is ticked, in the order of the page.
    var chosen: Items { items.filter(ticked.contains) }
    var count: Int { ticked.count }
    var hasAll: Bool { ticked.count == offered.count }

    func contains(_ id: String) -> Bool { ticked.contains(id) }

    /// True while a tap on this ticks it. A page may also show albums that are not part of its list.
    func isChoosing(_ id: String) -> Bool { isActive && offered.contains(id) }

    /// The page shows something else now. What is no longer there is not ticked either.
    func offer(_ items: Items) {
        self.items = items
        guard isActive else { return }
        offered = Set(items.ids)
        if !ticked.isSubset(of: offered) { ticked.formIntersection(offered) }
    }

    func toggle(_ id: String) {
        guard isChoosing(id) else { return }
        if ticked.remove(id) == nil { ticked.insert(id) }
    }

    func toggleAll() { ticked = hasAll ? [] : offered }

    fileprivate func begin(with id: String?) {
        offered = Set(items.ids)
        ticked = id.map { offered.contains($0) ? [$0] : [] } ?? []
        isActive = true
    }

    fileprivate func end() {
        isActive = false
        ticked = []
    }
}

extension Router {
    /// From here on a tap ticks instead of opening. The first one may be ticked already.
    func select(in selection: Selection, startingWith id: String? = nil) {
        endSelection()
        selection.begin(with: id)
        self.selection = selection
    }

    func endSelection() {
        selection?.end()
        selection = nil
    }
}
