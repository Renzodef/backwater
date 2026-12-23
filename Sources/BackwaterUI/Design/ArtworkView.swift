import BackwaterKit
import SwiftUI

public struct ArtworkView: View {
    private let id: String?
    private let size: ArtworkSize
    private let cornerRadius: CGFloat
    private let isCircle: Bool

    @Environment(AppModel.self) private var model
    @State private var loaded: LoadedArtwork?
    @State private var loadedID: String?

    private struct Request: Equatable {
        var id: String?
        var revision: Int
        /// A cover that could not be loaded is asked for again when the connection is back.
        var isOffline: Bool
    }

    public init(id: String?, size: ArtworkSize = .medium, cornerRadius: CGFloat = Theme.Radius.artwork, isCircle: Bool = false) {
        self.id = id?.isEmpty == true ? nil : id
        self.size = size
        self.cornerRadius = cornerRadius
        self.isCircle = isCircle
    }

    private var shape: AnyShape {
        isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    public var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let loaded {
                    Image(decorative: loaded.image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                } else {
                    ArtworkPlaceholder()
                }
            }
            .clipShape(shape)
            .overlay(shape.stroke(Theme.hairline, lineWidth: 0.5))
            .task(id: Request(id: id, revision: model.artworkRevision, isOffline: model.isOffline)) {
                if loadedID != id { loaded = nil }
                loadedID = id
                guard let id else { return }
                if let cached = model.artwork.cached(id: id, size: size) {
                    loaded = cached
                    return
                }
                guard let result = await model.artwork.artwork(id: id, size: size), !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { loaded = result }
            }
            .accessibilityHidden(true)
    }
}

struct ArtworkPlaceholder: View {
    var body: some View {
        ZStack {
            Rectangle().fill(Theme.raised)
            WaveMark()
                .stroke(Theme.inkFaint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .padding(.horizontal, 18)
                .frame(maxWidth: 120)
                .aspectRatio(2.4, contentMode: .fit)
        }
    }
}

public struct WaveMark: Shape {
    var lines = 3

    public init(lines: Int = 3) {
        self.lines = lines
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        for line in 0..<lines {
            let y = rect.minY + rect.height * (lines == 1 ? 0.5 : CGFloat(line) / CGFloat(lines - 1))
            let amplitude = rect.height * 0.16
            path.move(to: CGPoint(x: rect.minX, y: y))
            let steps = 40
            for step in 1...steps {
                let progress = CGFloat(step) / CGFloat(steps)
                let envelope = sin(progress * .pi)
                let offset = sin(progress * .pi * 3 + CGFloat(line) * 0.9) * amplitude * envelope
                path.addLine(to: CGPoint(x: rect.minX + rect.width * progress, y: y + offset))
            }
        }
        return path
    }
}

public struct BrandMark: View {
    private let size: CGFloat

    public init(size: CGFloat = 56) {
        self.size = size
    }

    public var body: some View {
        WaveMark(lines: 4)
            .stroke(Theme.ink, style: StrokeStyle(lineWidth: max(1.5, size / 28), lineCap: .round))
            .frame(width: size, height: size * 0.62)
            .accessibilityHidden(true)
    }
}

struct AmbientBackdrop: View {
    let palette: ArtworkPalette
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !animated || reduceMotion)) { context in
            let time = animated && !reduceMotion ? context.date.timeIntervalSinceReferenceDate * 0.12 : 0
            let driftX = Float(sin(time)) * 0.12
            let driftY = Float(cos(time * 0.8)) * 0.12
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.5 + driftX, 0.5 + driftY], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                palette.backdrop(2), palette.backdrop(3), palette.backdrop(3),
                palette.backdrop(2), palette.backdrop(0), palette.backdrop(1),
                palette.backdrop(0), palette.backdrop(1), palette.backdrop(1),
            ], smoothsColors: true)
        }
        .overlay(Color.black.opacity(0.18))
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
