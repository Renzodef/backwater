import BackwaterKit
import SwiftUI

/// The current server: its address and password, which can change without signing out, and the way out.
public struct AccountEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var remote = ""
    @State private var local = ""
    @State private var password = ""
    @State private var isSaving = false
    @State private var failure: String?
    @State private var isFilled = false
    @State private var confirmsSignOut = false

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
            Section {
                if let info = model.serverInfo {
                    LabeledContent("Server version") {
                        Text(verbatim: [info.type?.capitalized, info.serverVersion].compactMap { $0 }.joined(separator: " "))
                    }
                }
                Button("Sign out", role: .destructive) { confirmsSignOut = true }
                    .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                        Button("Sign out", role: .destructive) {
                            router.isSettingsPresented = false
                            Task { await model.signOut() }
                        }
                    } message: {
                        Text("Downloads on this device are removed. Nothing changes on your server.")
                    }
            }
        }
        .settingsForm(title: "Server")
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
