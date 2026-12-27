import BackwaterKit
import SwiftUI

/// A header while it is being typed.
struct HeaderDraft: Identifiable, Equatable {
    let id = UUID()
    var name = ""
    var value = ""

    init(_ header: ServerHeader? = nil) {
        name = header?.name ?? ""
        value = header?.value ?? ""
    }
}

extension [HeaderDraft] {
    /// What was filled in completely. A copied text often brings a line break along, and some copy the colon too.
    var headers: [ServerHeader] {
        compactMap { draft in
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":")))
            let value = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty || value.isEmpty ? nil : ServerHeader(name: name, value: value)
        }
    }
}

/// The name and the value of a header, in the form of the server page.
struct HeaderRow: View {
    @Binding var draft: HeaderDraft
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.standard) {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                TextField(text: $draft.name, prompt: Text(verbatim: "CF-Access-Client-Id").foregroundStyle(.tertiary)) { Text("Header") }
                    .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif
                SecureField("Value", text: $draft.value)
            }
            .labelsHidden()
            Button(role: .destructive, action: remove) {
                Image(systemName: "minus.circle")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.inkSoft)
            .accessibilityLabel(Text("Remove header"))
        }
    }
}
