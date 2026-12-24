import SwiftUI

public struct GlanceEntry: Sendable {
    public var glance: Glance?
    public var cover: CGImage?

    public init(glance: Glance?, cover: CGImage?) {
        self.glance = glance
        self.cover = cover
    }

    public func color(_ index: Int) -> Color {
        guard let colors = glance?.colors, colors.indices.contains(index), colors[index].count == 3 else {
            return index == 0 ? Color(red: 0.12, green: 0.24, blue: 0.23) : Color(red: 0.055, green: 0.053, blue: 0.050)
        }
        return Color(red: colors[index][0], green: colors[index][1], blue: colors[index][2])
    }
}

/// The lines of the icon, for when there is no cover.
private struct Waves: View {
    var body: some View {
        Image(systemName: "water.waves")
            .resizable()
            .scaledToFit()
            .foregroundStyle(Color(red: 0.498, green: 0.839, blue: 0.769).opacity(0.8))
    }
}

private struct Cover: View {
    let entry: GlanceEntry

    var body: some View {
        if let cover = entry.cover {
            Image(decorative: cover, scale: 1).resizable().scaledToFill()
        } else {
            ZStack {
                entry.color(0)
                Waves().frame(width: 44)
            }
        }
    }
}

private struct Titles: View {
    let entry: GlanceEntry
    let lines: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let glance = entry.glance {
                Text(verbatim: glance.title)
                    .font(.system(.headline, design: .serif, weight: .regular))
                    .lineLimit(lines)
                Text(verbatim: glance.artist)
                    .font(.caption)
                    .opacity(0.72)
                    .lineLimit(1)
            } else {
                Text(verbatim: "Backwater")
                    .font(.system(.headline, design: .serif, weight: .regular))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A square with the whole cover. The words sit on its darkened foot.
public struct SmallGlance<Play: View>: View {
    let entry: GlanceEntry
    let play: Play

    public init(entry: GlanceEntry, @ViewBuilder play: () -> Play) {
        self.entry = entry
        self.play = play()
    }

    public var body: some View {
        Color.clear
            .overlay { Cover(entry: entry) }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: entry.color(1).opacity(0.92), location: 0.86)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .topTrailing) { play.padding(10) }
            .overlay(alignment: .bottom) { Titles(entry: entry, lines: 1).padding(14) }
            .clipped()
    }
}

/// The cover on the left, words and controls on a page in its colours.
public struct MediumGlance<Controls: View>: View {
    let entry: GlanceEntry
    let controls: Controls

    public init(entry: GlanceEntry, @ViewBuilder controls: () -> Controls) {
        self.entry = entry
        self.controls = controls()
    }

    public var body: some View {
        HStack(spacing: 0) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { Cover(entry: entry) }
                .clipped()
            VStack(alignment: .leading, spacing: 0) {
                Titles(entry: entry, lines: 2)
                Spacer(minLength: 8)
                HStack(spacing: 10) { controls }
            }
            .padding(16)
        }
        .background(LinearGradient(colors: [entry.color(0), entry.color(1)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// How the buttons of the widget look.
public struct GlanceButton: View {
    let symbol: String

    public init(symbol: String) {
        self.symbol = symbol
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(.black.opacity(0.32), in: .circle)
            .contentShape(.circle)
    }
}
