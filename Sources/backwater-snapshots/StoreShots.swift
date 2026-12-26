import AppKit
import BackwaterKit
import BackwaterUI
import BackwaterWatch
import SwiftUI

/// The pictures for the App Store page, in the sizes Apple asks for. See `Tools/store_screenshots.sh`.
extension Snapshots {
    private struct Device {
        let folder: String
        let canvas: CGSize
        let screen: CGSize
        let scale: CGFloat
        let layout: LayoutMode
        let corner: CGFloat
        let captionSize: CGFloat
        /// The width of the screen on the canvas.
        let width: CGFloat
        let shots: [String]
    }

    private static let devices = [
        Device(folder: "iphone", canvas: CGSize(width: 440, height: 956), screen: CGSize(width: 402, height: 840), scale: 3,
               layout: .compact, corner: 44, captionSize: 34, width: 372,
               shots: ["1-library", "2-player", "3-lyrics", "4-wall", "5-search", "6-album"]),
        Device(folder: "ipad", canvas: CGSize(width: 1032, height: 1376), screen: CGSize(width: 1032, height: 1290), scale: 2,
               layout: .regular, corner: 32, captionSize: 52, width: 904,
               shots: ["1-library", "2-player", "4-wall", "6-album"]),
    ]

    static func store() async {
        let isItalian = Locale.preferredLanguages.first?.hasPrefix("it") == true
        let album = BackwaterPreview.albums[2]
        let shots: [(name: String, caption: (String, String), dark: Bool, prepare: (AppModel) -> Void, configure: (Router) -> Void)] = [
            ("1-library", ("Your music,\nfrom your own server", "La tua musica,\ndal tuo server"), false, { _ in }, { _ in }),
            ("2-player", ("A player tinted\nby the cover", "Un player con i colori\ndella copertina"), true, { _ in }, { $0.isNowPlayingPresented = true }),
            ("3-lyrics", ("Lyrics that\nfollow the song", "I testi seguono\nla canzone"), true, { _ in },
             { $0.isNowPlayingPresented = true; $0.panel = .lyrics }),
            ("4-wall", ("Years of albums\nat a glance", "Anni di album\nin uno sguardo"), false, { $0.preferences.coverSize = .wall }, { $0.startOffset = 700 }),
            ("5-search", ("Search while\nyou type", "Cerca mentre\nscrivi"), false, { _ in }, { $0.requestSearch(); $0.browser.query = "ma" }),
            // Without the link, so that the logo of another site is not on the store page.
            ("6-album", ("Download it,\nlisten anywhere", "Scarica e ascolta\novunque"), true, { $0.preferences.rateYourMusic = false }, { $0.path = [.album(album)] }),
        ]
        for device in devices {
            let folder = output.appending(path: device.folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for shot in shots where device.shots.contains(shot.name) && (only.isEmpty || only.contains(where: shot.name.hasPrefix)) {
                let view = screen(device.screen, dark: shot.dark, layout: device.layout, top: device.layout == .compact ? 18 : 0,
                                  prepare: shot.prepare, configure: shot.configure)
                guard let picture = await draw(view, size: device.screen, dark: shot.dark, scale: device.scale)?.cgImage else { continue }
                let page = StorePage(caption: isItalian ? shot.caption.1 : shot.caption.0, picture: picture, canvas: device.canvas,
                                     width: device.width, corner: device.corner, captionSize: device.captionSize)
                let renderer = ImageRenderer(content: page)
                renderer.scale = device.scale
                renderer.isOpaque = true
                guard let image = renderer.cgImage, let opaque = opaque(image),
                      let data = NSBitmapImageRep(cgImage: opaque).representation(using: .png, properties: [:]) else { continue }
                try? data.write(to: folder.appending(path: shot.name + ".png"))
                print("wrote \(device.folder)/\(shot.name).png \(opaque.width)×\(opaque.height)")
            }
        }
    }

    /// The watch app alone, as the store shows it: no caption and square corners. The size is that of a 46 mm watch.
    static func storeWatch() async {
        let folder = output.appending(path: "watch"), size = CGSize(width: 208, height: 248)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = watch(covers: await watchCovers(), arriving: 0)
        let album = WatchItem.album(BackwaterPreview.albums[1])
        let shots: [(name: String, top: CGFloat, view: AnyView)] = [
            ("1-home", 30, AnyView(NavigationStack { WatchHome(model: model) })),
            ("2-album", 30, AnyView(ItemPage(model: model, item: album) {})),
            ("3-iphone", 0, AnyView(PhonePage(model: model))),
        ]
        for shot in shots {
            let view = shot.view
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: shot.top) }
                .frame(width: size.width, height: size.height)
                .background(.black)
                .environment(\.colorScheme, .dark)
                .scrollIndicators(.never)
            guard let picture = await draw(view, size: size, dark: true, scale: 2)?.cgImage, let image = opaque(picture),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            try? data.write(to: folder.appending(path: shot.name + ".png"))
            print("wrote watch/\(shot.name).png \(image.width)×\(image.height)")
        }
    }

    /// App Store Connect refuses pictures with an alpha channel.
    private static func opaque(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

private struct StorePage: View {
    let caption: String
    let picture: CGImage
    let canvas: CGSize
    let width: CGFloat
    let corner: CGFloat
    let captionSize: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: caption)
                .font(.system(size: captionSize, weight: .medium, design: .serif))
                .foregroundStyle(Color(red: 0.09, green: 0.10, blue: 0.10))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, captionSize * 0.9)
            Image(decorative: picture, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width)
                .clipShape(.rect(cornerRadius: corner, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 1) }
                .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
            Spacer(minLength: 0)
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .top)
        .background(Color(red: 0.86, green: 0.91, blue: 0.89))
        .clipped()
    }
}
