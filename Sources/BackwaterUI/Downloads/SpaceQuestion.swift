import BackwaterKit
import SwiftUI

/// Something was asked for that does not fit on the device, and the user decides.
struct SpaceQuestion {
    var shortage: SpaceShortage
    var download: () async -> Void
}

struct SpaceAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    let isActive: Bool

    func body(content: Content) -> some View {
        content.alert("Not enough space", isPresented: Binding { isActive && model.spaceQuestion != nil } set: { if !$0 { model.spaceQuestion = nil } },
                      presenting: model.spaceQuestion) { question in
            Button("Download anyway") { Task { await question.download() } }
            Button("Cancel", role: .cancel) {}
        } message: { question in
            Text(verbatim: question.shortage.text + " " + String(localized: "What does not fit waits until there is room."))
        }
    }
}
