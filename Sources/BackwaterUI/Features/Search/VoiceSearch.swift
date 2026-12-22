#if os(iOS)
import AVFAudio
import Observation
@preconcurrency import Speech

/// Listens for one spoken search and returns its text. Playback pauses while the microphone is open.
@MainActor
@Observable
public final class VoiceSearch {
    public enum Failure: Error, Equatable {
        case notAllowed
        case unavailable
        case nothingHeard

        public var message: String {
            switch self {
            case .notAllowed: String(localized: "Allow the microphone and speech recognition for Backwater in the iPhone settings.")
            case .unavailable: String(localized: "Voice search is not available right now.")
            case .nothingHeard: String(localized: "I didn\u{2019}t hear anything. Try again.")
            }
        }
    }

    private enum Update: Sendable {
        case text(String, isFinal: Bool)
        case failed(noSpeech: Bool)
        case tick
    }

    private static let patience: TimeInterval = 6
    private static let pause: TimeInterval = 1.4
    private static let longest: TimeInterval = 12

    public private(set) var isListening = false
    public private(set) var transcript = ""

    @ObservationIgnored private var updates: AsyncStream<Update>.Continuation?
    @ObservationIgnored private var isCancelled = false

    public init() {}

    public static var needsPermission: Bool {
        SFSpeechRecognizer.authorizationStatus() == .notDetermined || AVAudioApplication.shared.recordPermission == .undetermined
    }

    public nonisolated static func requestAccess() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    public func cancel(resumesPlayback: Bool = true) {
        guard isListening else { return }
        if !resumesPlayback { AudioSessionBridge.resumesAfterListening = false }
        isCancelled = true
        updates?.finish()
    }

    public func listen(hints: [String], player: Player) async throws -> String {
        guard !isListening else { throw CancellationError() }
        isListening = true
        isCancelled = false
        transcript = ""
        defer { isListening = false }
        guard await Self.requestAccess() else { throw Failure.notAllowed }
        guard !isCancelled else { throw CancellationError() }
        guard let recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else { throw Failure.unavailable }

        AudioSessionBridge.resumesAfterListening = player.intendsToPlay
        AudioSessionBridge.onListeningInterrupted = { [weak self] in self?.cancel() }
        player.pause()
        defer {
            // A call or an unplugged output during the search may have changed this.
            let resumes = AudioSessionBridge.resumesAfterListening
            AudioSessionBridge.endListening(keepActive: resumes)
            if resumes { player.resumeAfterInterruption() }
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .search
        request.contextualStrings = hints
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let audio = AVAudioEngine()
        do {
            try AudioSessionBridge.configureListening()
            try Self.open(audio, for: request)
        } catch {
            throw Failure.unavailable
        }
        // The engine stops by itself when the microphone changes, for example from the phone to the car.
        let changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: audio, queue: nil) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isListening, !self.isCancelled, self.updates != nil else { return }
                try? Self.open(audio, for: request)
            }
        }

        let (stream, continuation) = AsyncStream.makeStream(of: Update.self)
        updates = continuation
        let recognition = Self.recognize(request, with: recognizer, into: continuation)
        let clock = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                continuation.yield(.tick)
            }
        }
        defer {
            NotificationCenter.default.removeObserver(changes)
            clock.cancel()
            updates = nil
            audio.inputNode.removeTap(onBus: 0)
            audio.stop()
            request.endAudio()
            recognition.cancel()
        }

        let start = Date()
        var deadline = start.addingTimeInterval(Self.patience)
        listening: for await update in stream {
            switch update {
            case .text(let text, let isFinal):
                if !text.isEmpty, text != transcript {
                    transcript = text
                    deadline = min(Date().addingTimeInterval(Self.pause), start.addingTimeInterval(Self.longest))
                }
                if isFinal { break listening }
            case .failed(let noSpeech):
                if transcript.isEmpty, !noSpeech, !isCancelled { throw Failure.unavailable }
                break listening
            case .tick:
                if Date() >= deadline { break listening }
            }
        }
        if isCancelled || Task.isCancelled { throw CancellationError() }
        let heard = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty else { throw Failure.nothingHeard }
        return heard
    }

    private static func open(_ audio: AVAudioEngine, for request: SFSpeechAudioBufferRecognitionRequest) throws {
        let format = audio.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.unavailable }
        audio.inputNode.removeTap(onBus: 0)
        feed(request, from: audio.inputNode)
        audio.prepare()
        try audio.start()
    }

    // These callbacks run on audio and speech threads, so they must not inherit the main actor.

    private nonisolated static func feed(_ request: SFSpeechAudioBufferRecognitionRequest, from node: AVAudioInputNode) {
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in request.append(buffer) }
    }

    private nonisolated static func recognize(_ request: SFSpeechRecognitionRequest, with recognizer: SFSpeechRecognizer,
                                              into updates: AsyncStream<Update>.Continuation) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            if let result {
                updates.yield(.text(result.bestTranscription.formattedString, isFinal: result.isFinal))
            }
            if let error = error as NSError? {
                // 1110 is "No speech detected".
                updates.yield(.failed(noSpeech: error.domain == "kAFAssistantErrorDomain" && error.code == 1110))
            }
        }
    }
}
#endif
