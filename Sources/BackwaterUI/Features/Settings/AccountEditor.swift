import BackwaterKit
import SwiftUI

/// Changes the address or the password of the current server without signing out.
public struct AccountEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var remote = ""
    @State private var local = ""
    @State private var password = ""
    @State private var isSaving = false
    @State private var failure: String?
    @State private var isFilled = false

    public init() {}

    private var hasChanges: Bool {
        remote != model.profile?.remoteURL?.absoluteString ?? "" || local != model.profile?.localURL?.absoluteString ?? "" || !password.isEmpty
    }

    private var canSave: Bool {
        hasChanges && !isSaving && !(remote.isEmpty && local.isEmpty)
    }

    public var body: some View {
        Form {
            Section("Address") {
                addressField("Server address", prompt: "https://music.example.org", text: $remote)
                addressField("Home network address", prompt: "192.168.1.20:4533", text: $local)
            }
            Section {
                LabeledContent("User") { Text(verbatim: model.profile?.username ?? "") }
                SecureField("New password", text: $password)
                #if os(iOS)
                    .textContentType(.password)
                #endif
            } header: {
                Text("Sign-in")
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    if let failure {
                        Text(verbatim: failure)
                            .foregroundStyle(.red)
                    }
                    Text("Leave the password empty to keep the current one. Your downloads stay. For another user or another server, sign out first.")
                }
            }
            Section {
                SettingsAction(title: "Save", isBusy: isSaving, action: save)
                    .disabled(!canSave)
            }
        }
        .settingsForm(title: "Address and password")
        .onAppear {
            guard !isFilled else { return }
            isFilled = true
            remote = model.profile?.remoteURL?.absoluteString ?? ""
            local = model.profile?.localURL?.absoluteString ?? ""
        }
    }

    private func addressField(_ title: LocalizedStringKey, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.hair) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField(text: text, prompt: Text(verbatim: prompt).foregroundStyle(.tertiary)) { Text(title) }
                .labelsHidden()
                .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
            #endif
        }
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        failure = nil
        Task {
            do {
                try await model.updateAccount(remote: remote, local: local, password: password)
                dismiss()
            } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            isSaving = false
        }
    }
}
