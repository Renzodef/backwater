import BackwaterKit
import SwiftUI

enum DownloadSymbol {
    static let downloaded = "arrow.down.circle.fill"
    /// Every song of an album or a playlist is here.
    static let complete = "checkmark.circle.fill"
    /// Of an album, only the songs with a star.
    static let stars = "star.fill"
    /// Of an album, nothing but favorites.
    static let favorites = "heart.fill"
    /// A favorite that no button removes while favorites are downloaded by themselves.
    static let staying = "lock.circle.fill"
}

/// How many songs of something are on the device, small enough to stand beside a name.
struct DownloadCountLabel: View {
    let count: DownloadCount

    var body: some View {
        if count.songs > 0 {
            HStack(spacing: 5) {
                part(count.part.symbols, count.songs, style: count.part.style)
                if count.staying > 0 { part([DownloadSymbol.staying], count.repeatsItself ? nil : count.staying, style: Theme.inkSoft) }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Theme.inkSoft)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: count.spoken))
        }
    }

    private func part(_ symbols: [String], _ number: Int?, style: ThemeColor) -> some View {
        HStack(spacing: 2) {
            ForEach(symbols, id: \.self) { Image(systemName: $0) }
                .foregroundStyle(style)
            if let number { Text(number, format: .number) }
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
    var alignment = HorizontalAlignment.leading
    /// In the list of favorites it goes without saying what they are.
    var isFavorites = false

    var body: some View {
        if count.songs > 0 {
            // Side by side where there is room for all the words, or else one below the other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.medium) { parts }
                VStack(alignment: alignment, spacing: 2) { parts }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Theme.inkSoft)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: count.spoken))
        }
    }

    @ViewBuilder private var parts: some View {
        part(count.part.symbols, Text(count.summary), style: count.part.style)
        if count.staying > 0 {
            part([DownloadSymbol.staying], isFavorites || count.part == .favorites && count.repeatsItself ? Text("Protected") : Text("\(count.staying) favorites"), style: Theme.inkSoft)
        }
    }

    private func part(_ symbols: [String], _ text: Text, style: ThemeColor) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.tight) {
            HStack(spacing: 2) {
                ForEach(symbols, id: \.self) { Image(systemName: $0) }
            }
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
                ForEach(count.part.symbols, id: \.self) { Image(systemName: $0) }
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

extension DownloadCount.Part {
    var symbols: [String] {
        switch self {
        case .everything: [DownloadSymbol.complete]
        case .stars: [DownloadSymbol.stars]
        case .starsAndFavorites: [DownloadSymbol.stars, DownloadSymbol.favorites]
        case .favorites: [DownloadSymbol.favorites]
        case .some: [DownloadSymbol.downloaded]
        }
    }

    /// Green when it is just what one of the choices brings.
    var style: ThemeColor { self == .some ? Theme.inkSoft : Theme.accent }

    /// As a choice in a menu.
    var title: LocalizedStringKey {
        switch self {
        case .everything, .starsAndFavorites, .some: "Whole album"
        case .stars: "Only stars"
        case .favorites: "Only favorites"
        }
    }

    var menuSymbol: String {
        switch self {
        case .everything, .starsAndFavorites, .some: "square.stack"
        case .stars: "star"
        case .favorites: "heart"
        }
    }
}

extension DownloadCount {
    /// The number of favorites that stay would be the same number once more.
    fileprivate var repeatsItself: Bool { staying == songs }

    fileprivate var summary: LocalizedStringResource {
        switch part {
        case .everything, .some: "\(songs) downloaded"
        case .stars: "\(songs) downloaded, only stars"
        case .starsAndFavorites: "\(songs) downloaded, stars and favorites"
        case .favorites: "\(songs) downloaded, only favorites"
        }
    }

    /// For VoiceOver. Empty without downloads.
    var spoken: String {
        guard songs > 0 else { return "" }
        let downloaded = String(localized: isComplete ? "Everything downloaded, \(songs) songs" : summary)
        return staying > 0 ? downloaded + ", " + String(localized: "\(staying) favorites that stay") : downloaded
    }
}
