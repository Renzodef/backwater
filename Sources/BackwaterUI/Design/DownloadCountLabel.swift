import BackwaterKit
import SwiftUI

enum DownloadSymbol {
    static let downloaded = "arrow.down.circle.fill"
    /// A favorite that no button removes while favorites are downloaded by themselves.
    static let staying = "lock.circle.fill"
}

/// How many songs of something are on the device, small enough to stand beside a name.
struct DownloadCountLabel: View {
    let count: DownloadCount

    var body: some View {
        if count.songs > 0 {
            HStack(spacing: 5) {
                part(DownloadSymbol.downloaded, count.songs)
                if count.staying > 0 { part(DownloadSymbol.staying, count.staying) }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Theme.inkSoft)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: count.spoken))
        }
    }

    private func part(_ symbol: String, _ number: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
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
                part(DownloadSymbol.downloaded, Text("\(count.songs) downloaded"))
                if count.staying > 0 { part(DownloadSymbol.staying, Text("\(count.staying) favorites")) }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Theme.inkSoft)
            .lineLimit(1)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: count.spoken))
        }
    }

    private func part(_ symbol: String, _ text: Text) -> some View {
        HStack(spacing: Theme.Space.tight) {
            Image(systemName: symbol)
            text
        }
    }
}

/// Over a cover that has no name beside it.
struct DownloadCountOverlay: View {
    let count: DownloadCount

    var body: some View {
        if count.songs > 0 {
            Text(count.songs, format: .number)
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
    /// For VoiceOver. Empty without downloads.
    var spoken: String {
        guard songs > 0 else { return "" }
        let downloaded = String(localized: "\(songs) downloaded")
        return staying > 0 ? downloaded + ", " + String(localized: "\(staying) favorites that stay") : downloaded
    }
}
