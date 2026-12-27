import BackwaterKit
import SwiftUI

/// The line that is being sung, filled word by word.
struct SungLine: View {
    let line: LyricLine

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let player = model.player
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.1 : nil, paused: !player.isPlaying)) { _ in
            text.textRenderer(WordFill(time: player.lyricsTime, isGradual: !reduceMotion))
        }
        .accessibilityLabel(Text(verbatim: line.text))
    }

    private var text: Text {
        line.pieces.reduce(Text(verbatim: "")) { text, piece in
            let part = Text(verbatim: piece.text)
            return Text("\(text)\(piece.word.map { part.customAttribute(SungWord(word: $0)) } ?? part)")
        }
    }
}

private struct SungWord: TextAttribute {
    let word: LyricWord
}

private struct WordFill: TextRenderer {
    let time: TimeInterval
    /// Without it a word lights up all at once.
    let isGradual: Bool

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for run in layout.flatMap({ $0 }) {
            guard let word = run[SungWord.self]?.word else {
                context.draw(run)
                continue
            }
            let progress = isGradual ? word.progress(at: time) : time >= word.start ? 1 : 0
            var faint = context
            faint.opacity = 0.38
            if progress < 1 { faint.draw(run) }
            guard progress > 0 else { continue }
            var bright = context
            if progress < 1 {
                // Tall letters reach outside of the line, so only the sides are cut.
                let bounds = run.typographicBounds.rect.insetBy(dx: 0, dy: -40)
                let width = bounds.width * progress
                let x = run.layoutDirection == .rightToLeft ? bounds.maxX - width : bounds.minX
                bright.clip(to: Path(CGRect(x: x, y: bounds.minY, width: width, height: bounds.height)))
            }
            bright.draw(run)
        }
    }
}
