import AVFoundation
import MediaPlayer

/// The real cover for the lock screen, while the car shows the lyrics in its place.
///
/// iOS has one picture for the lock screen and the car. Only the lock screen prefers an animated cover when there is one,
/// so the cover goes there as a short film in which nothing moves.
enum LockScreenCover {
    enum Shape: CaseIterable {
        case square
        case tall

        var key: String {
            switch self {
            case .square: MPNowPlayingInfoProperty1x1AnimatedArtwork
            case .tall: MPNowPlayingInfoProperty3x4AnimatedArtwork
            }
        }

        var size: CGSize {
            switch self {
            case .square: CGSize(width: 1080, height: 1080)
            case .tall: CGSize(width: 1080, height: 1440)
            }
        }
    }

    /// Without a cover only its colors are left, which is still not the lyrics.
    static func items(cover: CGImage?, palette: ArtworkPalette) -> [String: MPMediaItemAnimatedArtwork] {
        let supported = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        let id = UUID().uuidString
        return Dictionary(uniqueKeysWithValues: Shape.allCases.filter { supported.contains($0.key) }.map { shape in
            let film = StillFilm { picture(cover: cover, palette: palette, shape: shape) }
            return (shape.key, MPMediaItemAnimatedArtwork(artworkID: "\(id).\(shape)") { _, completion in
                completion(film.picture.map(NowPlayingCenter.platformImage))
            } videoAssetFileURLRequestHandler: { _, completion in
                Task { completion(await film.file()) }
            })
        })
    }

    static func picture(cover: CGImage?, palette: ArtworkPalette, shape: Shape) -> CGImage? {
        let size = shape.size
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        KaraokeCard.drawBackdrop(in: context, size: size, palette: palette)
        guard let cover else { return context.makeImage() }
        // The tall one runs behind the clock, so the cover keeps away from the edges.
        let side = shape == .square ? size.width : size.width * 0.82
        let scale = side / CGFloat(max(cover.width, cover.height))
        let fitted = CGSize(width: CGFloat(cover.width) * scale, height: CGFloat(cover.height) * scale)
        let frame = CGRect(x: (size.width - fitted.width) / 2, y: shape == .square ? (size.height - fitted.height) / 2 : size.height * 0.1,
                           width: fitted.width, height: fitted.height)
        if shape == .tall {
            context.addPath(CGPath(roundedRect: frame, cornerWidth: 28, cornerHeight: 28, transform: nil))
            context.clip()
        }
        context.interpolationQuality = .high
        context.draw(cover, in: frame)
        return context.makeImage()
    }
}

/// Made when the system asks for it, and deleted together with the artwork that refers to it.
final class StillFilm: @unchecked Sendable {
    private static let folder = {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LockScreenCovers", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private let url = folder.appending(path: "\(UUID().uuidString).mp4")
    private let lock = NSLock()
    private let draw: @Sendable () -> CGImage?
    private var drawn: CGImage?
    private var making: Task<URL?, Never>?

    init(_ draw: @escaping @Sendable () -> CGImage?) {
        self.draw = draw
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    var picture: CGImage? {
        lock.withLock {
            if drawn == nil { drawn = draw() }
            return drawn
        }
    }

    func file() async -> URL? {
        let task = lock.withLock {
            if let making { return making }
            let task = Task { [self] in
                guard let picture else { return URL?.none }
                do {
                    try await Self.write(picture, to: url)
                    return url
                } catch {
                    lock.withLock { making = nil }
                    return nil
                }
            }
            making = task
            return task
        }
        return await task.value
    }

    private static func write(_ picture: CGImage, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: picture.width,
            AVVideoHeightKey: picture.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: picture.width,
            kCVPixelBufferHeightKey as String: picture.height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool, let buffer = pixels(of: picture, from: pool) else { throw CocoaError(.fileWriteUnknown) }
        for second in 0..<4 {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(5))
            }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(second), timescale: 1)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        writer.endSession(atSourceTime: CMTime(value: 4, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    private static func pixels(of picture: CGImage, from pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created)
        guard let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: picture.width, height: picture.height,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        return buffer
    }
}
