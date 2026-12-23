import BackwaterKit
import CoreText
import SwiftUI

/// Draws the current lyric line as a square image, in the style of the lyrics screen.
/// It only uses Core Graphics and Core Text, so it also works while the app is in the background.
public enum KaraokeCard {
    private static let side: CGFloat = 1000
    private static let margin: CGFloat = 76
    private static let anchor: CGFloat = 0.3

    public static func render(_ frame: Lyrics.KaraokeFrame, palette: ArtworkPalette) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        drawBackdrop(in: context, size: CGSize(width: side, height: side), palette: palette)

        let width = side - margin * 2
        let current = frame.current ?? "\u{266A}"
        let size = fittingSize(for: current, width: width, height: side * 0.5)
        let small = min(max(size * 0.62, 50), 66)
        let gap = small * 0.62

        let currentBlock = Block(current, size: size, opacity: frame.current == nil ? 0.6 : 1, width: width)
        let top = min(side * anchor, side - margin - currentBlock.height)
        currentBlock.draw(in: context, x: margin, top: top, canvas: side)

        if let previous = frame.previous {
            let block = Block(previous, size: small, opacity: 0.5, width: width, maxLines: 2)
            if top - gap - block.height >= margin * 0.6 {
                block.draw(in: context, x: margin, top: top - gap - block.height, canvas: side)
            }
        }
        var next = top + currentBlock.height + gap
        for (offset, line) in frame.upcoming.enumerated() {
            let block = Block(line, size: small, opacity: offset == 0 ? 0.56 : 0.4, width: width, maxLines: 2)
            guard next + block.height <= side - margin * 0.6 else { break }
            block.draw(in: context, x: margin, top: next, canvas: side)
            next += block.height + gap * 0.8
        }
        return context.makeImage()
    }

    private static func fittingSize(for text: String, width: CGFloat, height: CGFloat) -> CGFloat {
        let words = text.split { $0.isWhitespace }.map(String.init)
        for size in stride(from: CGFloat(116), to: 60, by: -8) {
            let fitsWords = words.allSatisfy { Block($0, size: size, opacity: 1, width: .greatestFiniteMagnitude).width <= width }
            if fitsWords, Block(text, size: size, opacity: 1, width: width).height <= height { return size }
        }
        return 60
    }

    static func drawBackdrop(in context: CGContext, size: CGSize, palette: ArtworkPalette) {
        let environment = EnvironmentValues()
        let colors = (0..<4).map { palette.backdrop($0).resolve(in: environment).cgColor }
        context.setFillColor(colors[3])
        context.fill(CGRect(origin: .zero, size: size))
        let spots = [(0.1, 0.95), (0.95, 0.8), (0.15, 0.1)].map { CGPoint(x: size.width * $0, y: size.height * $1) }
        for (color, center) in zip(colors, spots) {
            guard let clear = color.copy(alpha: 0),
                  let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color, clear] as CFArray, locations: [0, 1])
            else { continue }
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: size.height * 0.85, options: [])
        }
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.06))
        context.fill(CGRect(origin: .zero, size: size))
    }

    private struct Block {
        private let lines: [CTLine]
        private let lineHeight: CGFloat
        private let ascent: CGFloat
        let width: CGFloat

        var height: CGFloat { lineHeight * CGFloat(lines.count) }

        init(_ text: String, size: CGFloat, opacity: CGFloat, width available: CGFloat, maxLines: Int = .max) {
            let font = KaraokeCard.font(size: size)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: opacity),
            ]
            let string = NSAttributedString(string: text, attributes: attributes)
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var lines: [CTLine] = []
            var start = 0
            while start < string.length {
                let rest = CFRange(location: start, length: string.length - start)
                let count = available == .greatestFiniteMagnitude ? rest.length : max(1, CTTypesetterSuggestLineBreak(typesetter, start, available))
                if lines.count == maxLines - 1, count < rest.length {
                    let line = CTTypesetterCreateLine(typesetter, rest)
                    let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attributes))
                    lines.append(CTLineCreateTruncatedLine(line, available, .end, ellipsis) ?? line)
                    break
                }
                lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
                start += count
            }
            self.lines = lines
            ascent = CTFontGetAscent(font)
            lineHeight = size * 1.16
            width = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth($0) }.max() ?? 0
        }

        func draw(in context: CGContext, x: CGFloat, top: CGFloat, canvas: CGFloat) {
            for (index, line) in lines.enumerated() {
                context.textPosition = CGPoint(x: x, y: canvas - top - lineHeight * CGFloat(index) - ascent)
                CTLineDraw(line, context)
            }
        }
    }

    private static func font(size: CGFloat) -> CTFont {
        #if canImport(UIKit)
        let base = UIFont.systemFont(ofSize: size, weight: .medium)
        return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        #else
        let base = NSFont.systemFont(ofSize: size, weight: .medium)
        return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        #endif
    }
}
