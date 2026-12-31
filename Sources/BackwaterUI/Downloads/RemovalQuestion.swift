import BackwaterKit
import SwiftUI

/// Asked before more than one download goes, also to say which ones stay.
struct RemovalQuestion {
    enum Scope {
        case some
        case everything
        /// The page of favorites, where removing also turns off what brings them.
        case favorites
    }

    var scope = Scope.some
    var count: DownloadCount
    var remove: (AppModel) -> Void

    private var isRefused: Bool { scope != .favorites && count.removable == 0 && count.staying > 0 }

    var canRemove: Bool { !isRefused }

    var title: LocalizedStringKey {
        if isRefused { return "Favorites stay on the device" }
        return scope == .everything ? "Remove every download?" : "Remove downloads?"
    }

    var message: String {
        if isRefused { return String(localized: "Download favorites is on. Take the heart away, or turn it off in Settings.") }
        if scope == .favorites { return String(localized: "This also turns off Download favorites. Songs that you downloaded yourself stay.") }
        var parts: [String] = []
        if count.removable > 0 { parts.append(String(localized: "\(count.removable) songs leave the device.")) }
        parts.append(String(localized: "The music stays on your server."))
        if count.staying > 0 { parts.append(String(localized: "\(count.staying) favorites stay, because Download favorites is on.")) }
        return parts.joined(separator: " ")
    }
}

struct RemovalAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    let isActive: Bool

    func body(content: Content) -> some View {
        content.alert(model.removalQuestion?.title ?? "Remove downloads?",
                      isPresented: Binding { isActive && model.removalQuestion != nil } set: { if !$0 { model.removalQuestion = nil } },
                      presenting: model.removalQuestion) { question in
            if question.canRemove {
                Button("Remove", role: .destructive) { question.remove(model) }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { question in
            Text(verbatim: question.message)
        }
    }
}
