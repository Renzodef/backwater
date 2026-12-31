import BackwaterKit
import SwiftUI

enum DownloadSymbol {
    static let downloaded = "arrow.down.circle.fill"
    /// Every song of an album or a playlist is here.
    static let complete = "checkmark.circle.fill"
    /// A favorite that no button removes while favorites are downloaded by themselves.
    static let staying = "lock.circle.fill"
}

/// How many songs of something are on the device, small enough to stand beside a name.
struct DownloadCountLabel: View {
    let count: DownloadCount

    var body: some View {
        if count.songs > 0 {
            HStack(spacing: 5) {
                part(count.symbol, count.songs, style: count.symbolStyle)
                if count.staying > 0 { part(DownloadSymbol.staying, count.staying, style: Theme.inkSoft) }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Theme.inkSoft)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: count.spoken))
        }
    }

    private func part(_ symbol: String, _ number: Int, style: ThemeColor) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
                .foregroundStyle(style)
            Text(number, format: .number)
        }
    }
}

/// A name with the count at its end, or below it where both do not fit side by side.
struct CountedLine<Name: View>: View {
    let count: DownloadCount
    @ViewBuilder let name: Name

    var body: some View {
        if count.songs == 0 {
            name
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.small) {
                    name
                    Spacer(minLength: 0)
                    DownloadCountLabel(count: count)
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    DownloadCountLabel(count: count)
                }
            }
        }
    }
}

/// The same with words, for the page of an album, an artist or a playlist. It explains the symbols too.
struct DownloadSummary: View {
    let count: DownloadCount

    var body: some View {
        if count.songs > 0 {
            HStack(spacing: Theme.Space.medium) {
                part(count.symbol, Text("\(count.songs) downloaded"), style: count.symbolStyle)
                if count.staying > 0 { part(DownloadSymbol.staying, Text("\(count.staying) favorites"), style: Theme.inkSoft) }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Theme.inkSoft)
            .lineLimit(1)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: count.spoken))
        }
    }

    private func part(_ symbol: String, _ text: Text, style: ThemeColor) -> some View {
        HStack(spacing: Theme.Space.tight) {
            Image(systemName: symbol)
                .foregroundStyle(style)
            text
        }
    }
}

/// Over a cover that has no name beside it.
struct DownloadCountOverlay: View {
    let count: DownloadCount

    var body: some View {
        if count.songs > 0 {
            HStack(spacing: 2) {
                Image(systemName: count.symbol)
                Text(count.songs, format: .number)
            }
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.black.opacity(0.55), in: .capsule)
            .padding(3)
        }
    }
}

extension DownloadCount {
    var symbol: String { isComplete ? DownloadSymbol.complete : DownloadSymbol.downloaded }
    var symbolStyle: ThemeColor { isComplete ? Theme.accent : Theme.inkSoft }

    /// For VoiceOver. Empty without downloads.
    var spoken: String {
        guard songs > 0 else { return "" }
        let downloaded = isComplete ? String(localized: "Everything downloaded, \(songs) songs") : String(localized: "\(songs) downloaded")
        return staying > 0 ? downloaded + ", " + String(localized: "\(staying) favorites that stay") : downloaded
    }
}
