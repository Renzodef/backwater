import BackwaterGlance
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(iOS)
import WidgetKit
#endif

/// Keeps the widget and the watch on the song that plays.
@MainActor
final class GlanceWriter {
    /// Something that is shown outside the app changed.
    var onChange: () -> Void = {}
    /// The cover for the watch, small enough to be sent with every change.
    private(set) var smallCover: Data?

    private unowned let player: Player
    private var written: Glance?
    private var writtenCover: ObjectIdentifier?
    private var pending: Task<Void, Never>?

    init(player: Player) {
        self.player = player
    }

    /// Several things change when a song starts, so this waits until they are done.
    func update() {
        #if os(iOS)
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.write()
        }
        #endif
    }

    func write() {
        #if os(iOS)
        pending?.cancel()
        defer { onChange() }
        guard let glance else { return }
        let image = player.artwork?.image
        let cover = image.map(ObjectIdentifier.init)
        guard glance != written || cover != writtenCover else { return }
        if cover != writtenCover || written == nil {
            GlanceStore.write(cover: image.flatMap { Self.thumbnail($0, side: 420) })
            smallCover = image.flatMap { Self.thumbnail($0, side: 240) }
        }
        GlanceStore.write(glance)
        written = glance
        writtenCover = cover
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    func clear() {
        #if os(iOS)
        pending?.cancel()
        written = nil
        writtenCover = nil
        smallCover = nil
        GlanceStore.clear()
        WidgetCenter.shared.reloadAllTimelines()
        onChange()
        #endif
    }

    var glance: Glance? {
        guard let song = player.currentSong else { return nil }
        let palette = player.artwork?.palette ?? .neutral
        return Glance(title: song.title, artist: song.artist ?? "", isPlaying: player.intendsToPlay,
                      colors: palette.backdropValues(0, 3).map { [$0.x, $0.y, $0.z] })
    }

    /// Small enough to be handed over quickly.
    static func thumbnail(_ image: CGImage, side: Int) -> Data? {
        let scale = Double(side) / Double(max(min(image.width, image.height), 1))
        let size = CGSize(width: Double(image.width) * min(scale, 1), height: Double(image.height) * min(scale, 1))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        let data = NSMutableData()
        guard let small = context.makeImage(), let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
