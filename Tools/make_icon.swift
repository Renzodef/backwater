import AppKit

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("usage: make_icon <AppIcon.appiconset>")
    exit(2)
}
let folder = URL(fileURLWithPath: arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func wave(in rect: CGRect, line: Int, lines: Int) -> CGPath {
    let path = CGMutablePath()
    let y = rect.minY + rect.height * (CGFloat(line) / CGFloat(lines - 1))
    let amplitude = rect.height * 0.13
    let steps = 96
    for step in 0...steps {
        let progress = CGFloat(step) / CGFloat(steps)
        let envelope = sin(progress * .pi)
        let offset = sin(progress * .pi * 3 + CGFloat(line) * 0.9) * amplitude * envelope
        let point = CGPoint(x: rect.minX + rect.width * progress, y: y + offset)
        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    return path
}

func render(side: Int, rounded: Bool) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                               samplesPerPixel: rounded ? 4 : 3, hasAlpha: rounded, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: rounded ? 0 : 32)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let size = CGFloat(side)
    let plate = rounded ? CGRect(x: size * 0.1, y: size * 0.1, width: size * 0.8, height: size * 0.8) : CGRect(x: 0, y: 0, width: size, height: size)
    context.saveGState()
    if rounded {
        context.addPath(CGPath(roundedRect: plate, cornerWidth: plate.width * 0.225, cornerHeight: plate.width * 0.225, transform: nil))
        context.clip()
    }
    let space = CGColorSpaceCreateDeviceRGB()
    let colors = [CGColor(red: 0.118, green: 0.129, blue: 0.125, alpha: 1), CGColor(red: 0.043, green: 0.043, blue: 0.039, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: plate.minX, y: plate.maxY), end: CGPoint(x: plate.maxX, y: plate.minY), options: [])
    let glowColors = [CGColor(red: 0.498, green: 0.839, blue: 0.769, alpha: 0.22), CGColor(red: 0.498, green: 0.839, blue: 0.769, alpha: 0)] as CFArray
    let glow = CGGradient(colorsSpace: space, colors: glowColors, locations: [0, 1])!
    context.drawRadialGradient(glow, startCenter: CGPoint(x: plate.midX, y: plate.minY + plate.height * 0.3), startRadius: 0,
                               endCenter: CGPoint(x: plate.midX, y: plate.minY + plate.height * 0.3), endRadius: plate.width * 0.62, options: [])
    let area = plate.insetBy(dx: plate.width * 0.2, dy: plate.height * 0.3)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(plate.width * 0.036)
    let lines = 4
    for line in 0..<lines {
        context.addPath(wave(in: area, line: line, lines: lines))
        let isAccent = line == 1
        context.setStrokeColor(isAccent ? CGColor(red: 0.498, green: 0.839, blue: 0.769, alpha: 1) : CGColor(red: 0.957, green: 0.941, blue: 0.910, alpha: 1))
        context.strokePath()
    }
    context.restoreGState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
try render(side: 1024, rounded: false).write(to: folder.appending(path: "icon-ios-1024.png"))
images.append(["filename": "icon-ios-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"])
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon-mac-\(points)@\(scale)x.png"
    try render(side: points * scale, rounded: true).write(to: folder.appending(path: name))
    images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appending(path: "Contents.json"))
print("icons written to \(folder.path)")
