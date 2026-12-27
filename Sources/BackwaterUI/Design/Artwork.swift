import CoreGraphics
import Foundation
import ImageIO
import BackwaterKit
import SwiftUI

public enum ArtworkSize: Int, Sendable {
    case thumbnail = 160
    case medium = 480
    case large = 1200
}

public struct ArtworkPalette: Equatable, Sendable {
    public var colors: [SIMD3<Double>]

    public static let neutral = ArtworkPalette(colors: [
        SIMD3(0.16, 0.17, 0.18), SIMD3(0.10, 0.11, 0.12), SIMD3(0.20, 0.19, 0.18), SIMD3(0.07, 0.07, 0.08),
    ])

    public func color(_ index: Int) -> Color {
        let value = colors[index % colors.count]
        return Color(red: value.x, green: value.y, blue: value.z)
    }

    public var accent: Color {
        let pick = colors.max { saturation($0) * (0.4 + luminance($0)) < saturation($1) * (0.4 + luminance($1)) } ?? colors[0]
        let lifted = mix(pick, SIMD3(1, 1, 1), max(0, 0.62 - luminance(pick)))
        return Color(red: lifted.x, green: lifted.y, blue: lifted.z)
    }

    public func backdrop(_ index: Int) -> Color {
        let toned = backdropValues(index)[0]
        return Color(red: toned.x, green: toned.y, blue: toned.z)
    }

    func backdropValues(_ indexes: Int...) -> [SIMD3<Double>] {
        indexes.map { index in
            let value = colors[index % colors.count]
            let depth = luminance(value)
            return mix(value, SIMD3(0.04, 0.04, 0.05), depth > 0.28 ? min(0.82, 0.45 + depth * 0.5) : 0.35)
        }
    }

    private func luminance(_ value: SIMD3<Double>) -> Double {
        0.2126 * value.x + 0.7152 * value.y + 0.0722 * value.z
    }

    private func saturation(_ value: SIMD3<Double>) -> Double {
        let high = max(value.x, value.y, value.z)
        let low = min(value.x, value.y, value.z)
        return high == 0 ? 0 : (high - low) / high
    }

    private func mix(_ first: SIMD3<Double>, _ second: SIMD3<Double>, _ amount: Double) -> SIMD3<Double> {
        first + (second - first) * min(max(amount, 0), 1)
    }

    static func extract(from image: CGImage) -> ArtworkPalette {
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .neutral }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        func average(_ columns: Range<Int>, _ rows: Range<Int>) -> SIMD3<Double> {
            var sum = SIMD3<Double>(0, 0, 0)
            var count = 0.0
            for row in rows {
                for column in columns {
                    let offset = (row * side + column) * 4
                    sum += SIMD3(Double(pixels[offset]), Double(pixels[offset + 1]), Double(pixels[offset + 2])) / 255
                    count += 1
                }
            }
            return sum / max(count, 1)
        }
        let half = side / 2
        return ArtworkPalette(colors: [
            average(0..<half, half..<side), average(half..<side, half..<side),
            average(0..<half, 0..<half), average(half..<side, 0..<half),
        ])
    }
}

public struct LoadedArtwork: @unchecked Sendable {
    public let image: CGImage
    public let palette: ArtworkPalette
}

public actor ArtworkLoader {
    public typealias URLProvider = @Sendable (String, Int) -> URL?

    private var cacheDirectory: URL
    private var pinnedDirectory: URL
    private let session: URLSession
    private var urlProvider: URLProvider?
    private nonisolated(unsafe) let memory = NSCache<NSString, Box>()
    private var inFlight: [String: Task<LoadedArtwork?, Never>] = [:]
    private var epoch = 0
    /// Covers of downloaded music are kept apart and do not count.
    private static let limit: Int64 = 500_000_000
    private var writtenSinceTrim: Int64 = 0
    /// Covers whose downloads were removed, so a request that is still running does not write them again.
    private var unpinned: Set<String> = []
    private var activeFetches = 0
    private var waitingFetches: [CheckedContinuation<Void, Never>] = []
    /// Navidrome prepares a few covers at a time and refuses requests beyond a short queue.
    private static let fetchLimit = 4
    private static let busyStatuses: Set<Int> = [429, 502, 503, 504]

    final class Box {
        let value: LoadedArtwork
        init(_ value: LoadedArtwork) { self.value = value }
    }

    public init(cacheDirectory: URL, pinnedDirectory: URL, session: URLSession? = nil) {
        self.cacheDirectory = cacheDirectory
        self.pinnedDirectory = pinnedDirectory
        self.session = session ?? Self.makeSession()
        memory.totalCostLimit = 96 * 1024 * 1024
    }

    /// Covers have their own cache with a limit, so the system must not keep a second copy.
    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // A server that does not answer must not hold up the other covers for long.
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }

    /// Two servers can use the same name for different covers, so each has its own folders.
    func open(cache: URL, pinned: URL) {
        guard cache != cacheDirectory || pinned != pinnedDirectory else { return }
        epoch += 1
        inFlight.removeAll()
        memory.removeAllObjects()
        unpinned.removeAll()
        cacheDirectory = cache
        pinnedDirectory = pinned
    }

    public func setURLProvider(_ provider: URLProvider?) {
        urlProvider = provider
    }

    /// Deletes the covers that were not seen for the longest time when there are too many.
    public func trim() {
        writtenSinceTrim = 0
        CacheTrimmer.trim(cacheDirectory, limit: Self.limit)
    }

    private func wrote(_ bytes: Int64) {
        writtenSinceTrim += bytes
        if writtenSinceTrim > Self.limit / 20 { trim() }
    }

    /// Nil when there is no such cover or no connection.
    private func fetch(_ id: String, _ size: ArtworkSize) async -> Data? {
        if activeFetches < Self.fetchLimit {
            activeFetches += 1
        } else {
            await withCheckedContinuation { waitingFetches.append($0) }
        }
        defer {
            // The newest request goes first, because its cover is the one on screen.
            if let next = waitingFetches.popLast() { next.resume() } else { activeFetches -= 1 }
        }
        for pause in [0, 1, 2, 4] {
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            guard let url = urlProvider?(id, size.rawValue), let (data, response) = try? await session.data(for: ServerGate.request(for: url)),
                  let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
            if status == 200 { return data }
            guard Self.busyStatuses.contains(status) else { return nil }
        }
        return nil
    }

    public nonisolated func cached(id: String, size: ArtworkSize) -> LoadedArtwork? {
        memory.object(forKey: "\(id)@\(size.rawValue)" as NSString)?.value
    }

    public func artwork(id: String, size: ArtworkSize) async -> LoadedArtwork? {
        let key = "\(id)@\(size.rawValue)"
        if let box = memory.object(forKey: key as NSString) { return box.value }
        if let task = inFlight[key] { return await task.value }
        let cacheFile = cacheDirectory.appending(path: Self.fileName(id, size))
        let pinnedFile = pinnedDirectory.appending(path: Self.fileName(id, .large))
        let started = epoch
        let task = Task<LoadedArtwork?, Never>.detached(priority: .userInitiated) { [weak self] in
            if id == Playlist.favoritesID {
                return FavoritesCover.render(side: size.rawValue).map { LoadedArtwork(image: $0, palette: .extract(from: $0)) }
            }
            if id.hasPrefix("demo:") {
                return ProceduralCover.render(seed: id, side: min(size.rawValue, 600)).map { LoadedArtwork(image: $0, palette: .extract(from: $0)) }
            }
            for file in [cacheFile, pinnedFile] {
                if let image = Self.decode(file: file, maxPixel: size.rawValue) {
                    if file == cacheFile { Self.markUsed(file) }
                    return LoadedArtwork(image: image, palette: .extract(from: image))
                }
            }
            guard let data = await self?.fetch(id, size), let image = Self.decode(data: data, maxPixel: size.rawValue) else { return nil }
            try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? data.write(to: cacheFile, options: .atomic)) != nil { await self?.wrote(Int64(data.count)) }
            return LoadedArtwork(image: image, palette: .extract(from: image))
        }
        inFlight[key] = task
        let result = await task.value
        guard started == epoch else { return result }
        inFlight[key] = nil
        if let result {
            memory.setObject(Box(result), forKey: key as NSString, cost: result.image.bytesPerRow * result.image.height)
        }
        return result
    }

    public func pin(id: String) async {
        unpinned.remove(id)
        let destination = pinnedDirectory.appending(path: Self.fileName(id, .large))
        guard !FileManager.default.fileExists(atPath: destination.path), !id.hasPrefix("demo:") else { return }
        let source = cacheDirectory.appending(path: Self.fileName(id, .large))
        try? FileManager.default.createDirectory(at: pinnedDirectory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: source.path) {
            try? FileManager.default.copyItem(at: source, to: destination)
            return
        }
        _ = await fetchPinned(id)
    }

    public func unpin(id: String) {
        unpinned.insert(id)
        try? FileManager.default.removeItem(at: pinnedDirectory.appending(path: Self.fileName(id, .large)))
    }

    public func clearCache() {
        epoch += 1
        inFlight.removeAll()
        writtenSinceTrim = 0
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    /// Fetches the covers of downloaded music again. A cover that cannot be fetched keeps its old file.
    /// Returns how many failed.
    public func refreshPinned(ids: Set<String>) async -> Int {
        unpinned.subtract(ids)
        return await withTaskGroup(of: Bool.self) { group in
            var waiting = ids.filter { !$0.hasPrefix("demo:") }.makeIterator()
            var failures = 0
            for _ in 0..<4 {
                guard let id = waiting.next() else { break }
                group.addTask { await self.fetchPinned(id) }
            }
            while let succeeded = await group.next() {
                if !succeeded { failures += 1 }
                if let id = waiting.next() { group.addTask { await self.fetchPinned(id) } }
            }
            return failures
        }
    }

    private func fetchPinned(_ id: String) async -> Bool {
        let folder = pinnedDirectory
        guard let data = await fetch(id, .large),
              Self.decode(data: data, maxPixel: ArtworkSize.thumbnail.rawValue) != nil else { return false }
        guard !unpinned.contains(id), folder == pinnedDirectory else { return true }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? data.write(to: folder.appending(path: Self.fileName(id, .large)), options: .atomic)) != nil
    }

    private static func markUsed(_ file: URL) {
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        guard date.timeIntervalSinceNow < -86_400 else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    static func fileName(_ id: String, _ size: ArtworkSize) -> String {
        "\(SafeFileName.make(id))-\(size.rawValue).img"
    }

    static func decode(file: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return thumbnail(source, maxPixel)
    }

    static func decode(data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source, maxPixel)
    }

    private static func thumbnail(_ source: CGImageSource, _ maxPixel: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary)
    }
}

enum ProceduralCover {
    static func render(seed: String, side: Int) -> CGImage? {
        var state = seed.utf8.reduce(UInt64(1_469_598_103_934_665_603)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        func color(_ hue: Double, _ saturation: Double, _ brightness: Double) -> CGColor {
            let sector = (hue - floor(hue)) * 6
            let chroma = brightness * saturation
            let second = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
            let match = brightness - chroma
            let (red, green, blue): (Double, Double, Double) = switch Int(sector) {
            case 0: (chroma, second, 0)
            case 1: (second, chroma, 0)
            case 2: (0, chroma, second)
            case 3: (0, second, chroma)
            case 4: (second, 0, chroma)
            default: (chroma, 0, second)
            }
            return CGColor(srgbRed: red + match, green: green + match, blue: blue + match, alpha: 1)
        }
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let size = Double(side)
        let hue = random()
        let dark = random() > 0.45
        let base = color(hue, 0.35 + random() * 0.4, dark ? 0.16 + random() * 0.14 : 0.78 + random() * 0.16)
        let ink = color(hue + 0.08 + random() * 0.4, 0.5 + random() * 0.45, dark ? 0.75 + random() * 0.2 : 0.2 + random() * 0.25)
        let second = color(hue + 0.5, 0.3 + random() * 0.5, dark ? 0.45 : 0.55)
        context.setFillColor(base)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        switch Int(random() * 5) {
        case 0:
            let center = CGPoint(x: size * (0.3 + random() * 0.4), y: size * (0.3 + random() * 0.4))
            context.setStrokeColor(ink)
            let rings = 5 + Int(random() * 9)
            for ring in 1...rings {
                context.setLineWidth(size * 0.004 * Double(1 + ring % 3))
                context.strokeEllipse(in: CGRect(x: center.x - size * 0.07 * Double(ring), y: center.y - size * 0.07 * Double(ring),
                                                 width: size * 0.14 * Double(ring), height: size * 0.14 * Double(ring)))
            }
        case 1:
            context.setFillColor(second)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size * (0.25 + random() * 0.3)))
            context.setFillColor(ink)
            let radius = size * (0.16 + random() * 0.16)
            context.fillEllipse(in: CGRect(x: size * (0.2 + random() * 0.5) - radius, y: size * (0.35 + random() * 0.3) - radius,
                                           width: radius * 2, height: radius * 2))
        case 2:
            context.setStrokeColor(ink)
            context.setLineWidth(size * 0.006)
            let waves = 7 + Int(random() * 8)
            let amplitude = size * (0.02 + random() * 0.05)
            let period = 1.5 + random() * 3
            for wave in 0..<waves {
                let baseline = size * (0.12 + 0.76 * Double(wave) / Double(waves - 1))
                context.move(to: CGPoint(x: 0, y: baseline))
                for step in 0...60 {
                    let x = size * Double(step) / 60
                    let fade = sin(Double(step) / 60 * .pi)
                    context.addLine(to: CGPoint(x: x, y: baseline + sin(Double(step) / 60 * .pi * 2 * period + Double(wave) * 0.6) * amplitude * fade))
                }
                context.strokePath()
            }
        case 3:
            context.setFillColor(ink)
            let columns = 3 + Int(random() * 4)
            let cell = size / Double(columns)
            for row in 0..<columns {
                for column in 0..<columns where random() > 0.45 {
                    let inset = cell * 0.18
                    let rect = CGRect(x: Double(column) * cell + inset, y: Double(row) * cell + inset, width: cell - inset * 2, height: cell - inset * 2)
                    if random() > 0.5 { context.fillEllipse(in: rect) } else { context.fill(rect) }
                }
            }
        default:
            context.setFillColor(second)
            context.move(to: CGPoint(x: 0, y: 0))
            context.addLine(to: CGPoint(x: size, y: 0))
            context.addLine(to: CGPoint(x: size, y: size * (0.2 + random() * 0.5)))
            context.addLine(to: CGPoint(x: 0, y: size * (0.4 + random() * 0.5)))
            context.fillPath()
            context.setFillColor(ink)
            context.fill(CGRect(x: size * 0.1, y: size * (0.1 + random() * 0.6), width: size * (0.2 + random() * 0.5), height: size * 0.035))
        }
        return context.makeImage()
    }
}
