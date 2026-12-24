import BackwaterGlance
import ImageIO
import SwiftUI
import WidgetKit

@main
struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NowPlaying", provider: GlanceProvider()) { GlanceWidgetView(entry: $0) }
            .configurationDisplayName("Now playing")
            .description("The cover of what plays, with a button to go on listening.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
            .contentMarginsDisabled()
    }
}

struct GlanceTimelineEntry: TimelineEntry {
    let date: Date
    let entry: GlanceEntry
}

/// The app asks for a new timeline when something changes, so one entry is enough.
struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceTimelineEntry {
        GlanceTimelineEntry(date: .now, entry: GlanceEntry(glance: nil, cover: nil))
    }

    func getSnapshot(in context: Context, completion: @escaping (GlanceTimelineEntry) -> Void) {
        completion(current)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceTimelineEntry>) -> Void) {
        completion(Timeline(entries: [current], policy: .never))
    }

    private var current: GlanceTimelineEntry {
        let stored = GlanceStore.read()
        let cover = stored?.cover.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        return GlanceTimelineEntry(date: .now, entry: GlanceEntry(glance: stored?.glance, cover: cover))
    }
}

struct GlanceWidgetView: View {
    let entry: GlanceTimelineEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            Button(intent: TogglePlayback()) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: symbol).font(.title2)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .containerBackground(.clear, for: .widget)
        case .systemMedium:
            MediumGlance(entry: entry.entry) {
                playButton
                Button(intent: PlayNextSong()) { GlanceButton(symbol: "forward.fill") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next")
            }
            .containerBackground(entry.entry.color(1), for: .widget)
        default:
            SmallGlance(entry: entry.entry) { playButton }
                .containerBackground(entry.entry.color(1), for: .widget)
        }
    }

    private var isPlaying: Bool { entry.entry.glance?.isPlaying == true }
    private var symbol: String { isPlaying ? "pause.fill" : "play.fill" }
    private var label: LocalizedStringKey { isPlaying ? "Pause" : "Play" }

    private var playButton: some View {
        Button(intent: TogglePlayback()) { GlanceButton(symbol: symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}
