import BackwaterKit
import SwiftUI

/// The field under the thumb. It is always there, on every page.
struct SearchField: View {
    @FocusState private var isFocused: Bool
    #if os(macOS)
    /// A Mac puts the cursor in the first field of a new window. Here that would open the search.
    @State private var isReady = false
    #endif

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    #if os(iOS)
    @State private var voice = VoiceSearch()
    @State private var voiceFailure: VoiceSearch.Failure?
    /// True from the tap on the microphone, before the system starts listening, until something is heard or typed.
    @State private var awaitsVoice = false
    #endif

    var body: some View {
        @Bindable var browser = router.browser
        HStack(spacing: Theme.Space.small) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.inkSoft)
                .accessibilityHidden(true)
            TextField("Search your music", text: $browser.query, prompt: Text("Search your music").foregroundStyle(Theme.inkSoft))
                .textFieldStyle(.plain)
                .font(.body)
                .foregroundStyle(Theme.ink)
                .focused($isFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityAddTraits(.isSearchField)
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #else
                .disabled(!isReady)
                .task {
                    try? await Task.sleep(for: .milliseconds(500))
                    isReady = true
                }
                .onExitCommand(perform: clearOrClose)
            #endif
            // It comes and goes, so it stands where nothing else has to make room for it.
            if !browser.isSearching, !model.downloads.arriving.isEmpty {
                ArrivingButton()
                    .transition(.opacity)
            }
            #if os(iOS)
            Button(voice.isListening ? "Stop listening" : "Voice search", systemImage: voice.isListening ? "waveform" : "microphone", action: listen)
                .buttonStyle(IconButtonStyle(size: 44))
                .foregroundStyle(voice.isListening ? Theme.accent : Theme.inkSoft)
                .symbolEffect(.variableColor.iterative, isActive: voice.isListening)
            #endif
            if browser.isSearching {
                Button(router.canClearSearch ? "Clear" : "Close search", systemImage: router.canClearSearch ? "xmark.circle.fill" : "xmark", action: clearOrClose)
                    .buttonStyle(IconButtonStyle(size: 44))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(minHeight: 52)
        // The whole strip opens the field, not only its text.
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onChange(of: isFocused) { _, focused in
            router.isSearchFocused = focused
            if focused {
                stopListening()
                router.beginSearch()
            } else {
                left()
            }
        }
        .onChange(of: router.isSearchFocused) { _, focused in isFocused = focused }
        #if os(iOS)
        .onChange(of: voice.transcript) { _, text in
            if awaitsVoice, !text.isEmpty { browser.query = text }
        }
        .alert(voiceFailure?.message ?? "", isPresented: Binding { voiceFailure != nil } set: { if !$0 { voiceFailure = nil } }) {
            if voiceFailure == .notAllowed, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: settings)
            }
            Button("OK", role: .cancel) {}
        }
        #endif
    }

    /// The first press takes the text away, the next one closes the search.
    private func clearOrClose() {
        stopListening()
        if router.canClearSearch {
            router.clearSearch()
        } else {
            isFocused = false
            router.cancelSearch()
        }
    }

    private func left() {
        #if os(iOS)
        // The keyboard also goes away to make room for the voice.
        if awaitsVoice { return }
        #endif
        router.searchFieldLeft()
    }

    /// Whoever starts to type has changed their mind about speaking.
    private func stopListening() {
        #if os(iOS)
        awaitsVoice = false
        voice.cancel()
        #endif
    }

    #if os(iOS)
    private func listen() {
        guard !voice.isListening else { return voice.cancel() }
        awaitsVoice = true
        router.beginSearch()
        isFocused = false
        Task {
            var failure: VoiceSearch.Failure?
            do {
                let heard = try await voice.listen(hints: model.spokenHints, player: model.player)
                if awaitsVoice { router.browser.query = heard }
            } catch {
                failure = error as? VoiceSearch.Failure
            }
            guard awaitsVoice else { return }
            awaitsVoice = false
            voiceFailure = failure
            // Nothing was said, so the page that was open comes back.
            if router.browser.needle.isEmpty { router.cancelSearch() }
        }
    }
    #endif
}
