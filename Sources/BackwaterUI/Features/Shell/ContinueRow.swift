import SwiftUI

/// Stands in for the small player when the last music played on another device.
struct ContinueRow: View {
    let offer: QueueElsewhere

    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Theme.Space.tight) {
            Button {
                model.continueFromElsewhere()
            } label: {
                HStack(spacing: Theme.Space.medium) {
                    ArtworkView(id: offer.song.coverArt, size: .thumbnail, cornerRadius: 5)
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Label(offer.title, systemImage: offer.symbol)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.accent)
                        Text(verbatim: [offer.song.title, offer.song.artist].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                    }
                    .shrinksToFit(lines: 2)
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            Button("Not now", systemImage: "xmark") { model.dismissQueueElsewhere() }
                .font(.footnote.weight(.medium))
                .buttonStyle(IconButtonStyle(size: 44))
                .foregroundStyle(Theme.inkSoft)
        }
        .padding(.leading, 14)
        .padding(.trailing, Theme.Space.tight)
        .padding(.vertical, Theme.Space.small)
    }
}
