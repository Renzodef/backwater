import AppIntents
import BackwaterGlance

/// Starts or pauses the music from the widget, the Shortcuts app or the Action button.
struct TogglePlayback: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or pause"
    static let description = IntentDescription("Goes on with the music in Backwater, or pauses it.")

    func perform() async throws -> some IntentResult {
        await PlaybackActions.perform?(.toggle)
        return .result()
    }
}

struct PlayNextSong: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next song"
    static let description = IntentDescription("Skips to the next song of the queue in Backwater.")

    func perform() async throws -> some IntentResult {
        await PlaybackActions.perform?(.next)
        return .result()
    }
}
