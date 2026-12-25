import SwiftUI

/// How close a picture is and how far it was moved. It never gets smaller than the window and never leaves it.
struct PictureZoom: Equatable {
    static let closest: CGFloat = 4
    static let doubleTap: CGFloat = 2.5

    var scale: CGFloat = 1
    var offset = CGSize.zero

    /// Closer or further, while the point under the fingers stays where it is.
    func scaled(by factor: CGFloat, around anchor: UnitPoint, picture: CGSize, window: CGSize) -> PictureZoom {
        let next = min(max(scale * factor, 1), Self.closest)
        let point = CGPoint(x: (anchor.x - 0.5) * window.width, y: (anchor.y - 0.5) * window.height)
        let change = next / scale
        let moved = CGSize(width: point.x - (point.x - offset.width) * change, height: point.y - (point.y - offset.height) * change)
        return PictureZoom(scale: next, offset: moved).inside(picture: picture, window: window)
    }

    func moved(by distance: CGSize, picture: CGSize, window: CGSize) -> PictureZoom {
        PictureZoom(scale: scale, offset: CGSize(width: offset.width + distance.width, height: offset.height + distance.height))
            .inside(picture: picture, window: window)
    }

    private func inside(picture: CGSize, window: CGSize) -> PictureZoom {
        let fit = picture.width > 0 && picture.height > 0 ? min(window.width / picture.width, window.height / picture.height) : 0
        func limit(_ value: CGFloat, _ length: CGFloat, _ room: CGFloat) -> CGFloat {
            let spare = max(0, (length * fit * scale - room) / 2)
            return min(max(value, -spare), spare)
        }
        return PictureZoom(scale: scale, offset: CGSize(width: limit(offset.width, picture.width, window.width),
                                                       height: limit(offset.height, picture.height, window.height)))
    }
}

/// A picture on a page that opens whole and large when it is tapped.
struct PictureButton<Label: View>: View {
    let id: String?
    let name: String
    let cornerRadius: CGFloat
    @ViewBuilder let label: Label

    /// The next song may bring another cover. The one that was tapped stays.
    private struct Opened: Identifiable {
        let id: String
        let name: String
    }

    @Environment(AppModel.self) private var model
    @State private var opened: Opened?
    @Namespace private var namespace

    var body: some View {
        Button { opened = id.map { Opened(id: $0, name: name) } } label: {
            label
                // A cover that is not square reaches beyond its frame, where it would take the taps of others.
                .contentShape(.rect(cornerRadius: cornerRadius))
                #if os(iOS)
                .matchedTransitionSource(id: "picture", in: namespace) { $0.clipShape(.rect(cornerRadius: cornerRadius)) }
                #endif
        }
        .buttonStyle(PressableStyle())
        .disabled(id == nil)
        .accessibilityLabel("Show picture")
        #if os(iOS)
        .fullScreenCover(item: $opened) { viewer($0).navigationTransition(.zoom(sourceID: "picture", in: namespace)) }
        #else
        .sheet(item: $opened) { viewer($0) }
        #endif
    }

    private func viewer(_ picture: Opened) -> some View {
        PictureViewer(id: picture.id, name: picture.name).environment(model)
    }
}

/// One picture, whole and as large as the window allows. A pinch or a double tap brings it closer.
public struct PictureViewer: View {
    private let id: String
    private let name: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: LoadedArtwork?
    @State private var zoom = PictureZoom()
    /// Where the current pinch or drag began.
    @State private var start: PictureZoom?

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let picture {
                    let size = CGSize(width: picture.image.width, height: picture.image.height)
                    Image(picture.image, scale: 1, label: Text(verbatim: name))
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(zoom.scale)
                        .offset(zoom.offset)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .contentShape(.rect)
                        .gesture(doubleTap(size, proxy.size))
                        .gesture(pinch(size, proxy.size))
                        .gesture(drag(size, proxy.size), isEnabled: zoom.scale > 1)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .background(.black)
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .buttonStyle(IconButtonStyle())
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .background(.black.opacity(0.35), in: .circle)
                .keyboardShortcut(.cancelAction)
                .padding(Theme.Space.medium)
        }
        .environment(\.colorScheme, .dark)
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 720, minHeight: 480, idealHeight: 720)
        #endif
        .task {
            // The page behind has already loaded a smaller one.
            picture = model.artwork.cached(id: id, size: .medium)
            if let large = await model.artwork.artwork(id: id, size: .large) { picture = large }
        }
    }

    private func pinch(_ picture: CGSize, _ window: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let base = start ?? zoom
                start = base
                zoom = base.scaled(by: value.magnification, around: value.startAnchor, picture: picture, window: window)
            }
            .onEnded { _ in start = nil }
    }

    private func drag(_ picture: CGSize, _ window: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                let base = start ?? zoom
                start = base
                zoom = base.moved(by: value.translation, picture: picture, window: window)
            }
            .onEnded { _ in start = nil }
    }

    private func doubleTap(_ picture: CGSize, _ window: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2).onEnded { value in
            let anchor = UnitPoint(x: value.location.x / max(window.width, 1), y: value.location.y / max(window.height, 1))
            withAnimation(reduceMotion ? nil : Theme.Motion.settle) {
                zoom = zoom.scale > 1 ? PictureZoom() : zoom.scaled(by: PictureZoom.doubleTap, around: anchor, picture: picture, window: window)
            }
        }
    }
}
