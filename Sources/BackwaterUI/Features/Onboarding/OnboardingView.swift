import BackwaterKit
import SwiftUI

struct OnboardingView: View {
    private enum Field: Hashable {
        case server
        case local
        case username
        case password
    }

    @Environment(AppModel.self) private var model
    @State private var server = ""
    @State private var local = ""
    @State private var username = ""
    @State private var password = ""
    @State private var showsLocal = false
    @State private var isConnecting = false
    @State private var failure: String?
    @FocusState private var focus: Field?

    init() {}

    private var canConnect: Bool {
        !(server.isEmpty && local.isEmpty) && !username.isEmpty && !password.isEmpty && !isConnecting
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: Theme.Space.standard) {
                    BrandMark(size: 56)
                    Text(verbatim: "Backwater")
                        .font(.system(.largeTitle, design: .serif, weight: .regular))
                        .foregroundStyle(Theme.ink)
                    Text("Your Navidrome library, on every screen you own.")
                        .font(.title3)
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 48)

                VStack(alignment: .leading, spacing: Theme.Space.large) {
                    LineField(title: "Server address", prompt: "https://music.example.org", text: $server)
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { focus = showsLocal ? .local : .username }
                    #if os(iOS)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                    #endif
                    if showsLocal {
                        LineField(title: "Home network address", prompt: "192.168.1.20:4533", text: $local)
                            .focused($focus, equals: .local)
                            .submitLabel(.next)
                            .onSubmit { focus = .username }
                        #if os(iOS)
                            .keyboardType(.URL)
                        #endif
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    } else {
                        Button {
                            withAnimation(Theme.Motion.settle) { showsLocal = true }
                        } label: {
                            Label("Add a home network address", systemImage: "plus")
                                .font(.subheadline)
                                .foregroundStyle(Theme.accent)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                    LineField(title: "Username", prompt: "", text: $username)
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                    #if os(iOS)
                        .textContentType(.username)
                    #endif
                    LineField(title: "Password", prompt: "", text: $password, isSecure: true)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { connect() }
                    #if os(iOS)
                        .textContentType(.password)
                    #endif
                }

                VStack(alignment: .leading, spacing: Theme.Space.standard) {
                    if let failure {
                        Label {
                            Text(verbatim: failure)
                        } icon: {
                            Image(systemName: "exclamationmark.circle")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                    }
                    Button(action: connect) {
                        if isConnecting {
                            ProgressView().tint(Theme.background)
                        } else {
                            Text("Connect")
                        }
                    }
                    .buttonStyle(CapsuleActionStyle(.filled))
                    .disabled(!canConnect)
                    Button("Try the public demo server") {
                        server = "https://demo.navidrome.org"
                        username = "demo"
                        password = "demo"
                        connect()
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSoft)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.plain)
                    .disabled(isConnecting)
                }

                Text("The home address is tried first, so playback stays on your network when you are there. Your password is never stored: only a salted token is kept in the keychain.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, Theme.Space.section)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
    }

    private func connect() {
        guard canConnect else { return }
        focus = nil
        isConnecting = true
        failure = nil
        Task {
            do {
                try await model.signIn(remote: server, local: local, username: username, password: password)
            } catch {
                withAnimation(Theme.Motion.quick) {
                    failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
            isConnecting = false
        }
    }
}

struct LineField: View {
    let title: LocalizedStringKey
    let prompt: String
    @Binding var text: String
    var isSecure = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            Eyebrow(title)
            Group {
                if isSecure {
                    SecureField(text: $text, prompt: Text(verbatim: prompt)) { Text(title) }
                } else {
                    TextField(text: $text, prompt: Text(verbatim: prompt)) { Text(title) }
                        .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                }
            }
            .textFieldStyle(.plain)
            .font(.title3)
            .foregroundStyle(Theme.ink)
            .frame(minHeight: 36)
            Hairline()
        }
    }
}
