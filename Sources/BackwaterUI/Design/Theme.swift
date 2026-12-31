import SwiftUI

public enum LayoutMode: Sendable {
    case compact
    case regular
}

extension EnvironmentValues {
    @Entry public var layoutMode: LayoutMode = .compact
    @Entry public var usesSolidChrome: Bool = false
}

struct ChromeSurface<S: Shape>: ViewModifier {
    let shape: S
    var isInteractive = false
    var isOnArtwork = false

    @Environment(\.usesSolidChrome) private var usesSolidChrome

    func body(content: Content) -> some View {
        if usesSolidChrome {
            content
                .background(isOnArtwork ? AnyShapeStyle(.white.opacity(0.16)) : AnyShapeStyle(Theme.surface.opacity(0.97)), in: shape)
                .overlay(shape.stroke(Theme.hairline, style: StrokeStyle(lineWidth: isOnArtwork ? 0 : 1, lineJoin: .round)))
                .shadow(color: .black.opacity(isOnArtwork ? 0 : 0.14), radius: 18, y: 8)
        } else {
            content.glassEffect(isInteractive ? .regular.interactive() : .regular, in: shape)
        }
    }
}

extension View {
    func chrome(in shape: some Shape, isInteractive: Bool = false, isOnArtwork: Bool = false) -> some View {
        modifier(ChromeSurface(shape: shape, isInteractive: isInteractive, isOnArtwork: isOnArtwork))
    }
}

public struct ThemeColor: ShapeStyle, Sendable {
    let light: Color
    let dark: Color

    public func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorScheme == .dark ? dark : light
    }

    public func color(for scheme: ColorScheme) -> Color {
        scheme == .dark ? dark : light
    }
}

public enum Theme {
    public static let background = ThemeColor(light: Color(red: 0.968, green: 0.956, blue: 0.933), dark: Color(red: 0.055, green: 0.053, blue: 0.050))
    public static let surface = ThemeColor(light: Color(red: 1.0, green: 0.992, blue: 0.976), dark: Color(red: 0.102, green: 0.098, blue: 0.092))
    public static let raised = ThemeColor(light: Color(red: 0.930, green: 0.915, blue: 0.885), dark: Color(red: 0.150, green: 0.144, blue: 0.134))
    public static let ink = ThemeColor(light: Color(red: 0.090, green: 0.086, blue: 0.078), dark: Color(red: 0.957, green: 0.941, blue: 0.910))
    public static let inkSoft = ThemeColor(light: Color(red: 0.400, green: 0.384, blue: 0.350), dark: Color(red: 0.670, green: 0.645, blue: 0.600))
    public static let inkFaint = ThemeColor(light: Color(red: 0.610, green: 0.590, blue: 0.550), dark: Color(red: 0.440, green: 0.420, blue: 0.385))
    public static let hairline = ThemeColor(light: Color.black.opacity(0.10), dark: Color.white.opacity(0.10))
    public static let accent = ThemeColor(light: Color(red: 0.063, green: 0.431, blue: 0.384), dark: Color(red: 0.498, green: 0.839, blue: 0.769))

    public enum Space {
        public static let hair: CGFloat = 2
        public static let tight: CGFloat = 4
        public static let small: CGFloat = 8
        public static let medium: CGFloat = 12
        public static let standard: CGFloat = 16
        public static let large: CGFloat = 24
        public static let section: CGFloat = 36
        public static let screen: CGFloat = 20
    }

    public enum Radius {
        public static let artwork: CGFloat = 6
        public static let hero: CGFloat = 10
        public static let card: CGFloat = 16
        public static let dock: CGFloat = 28
    }

    public enum Motion {
        public static let settle = Animation.spring(duration: 0.42, bounce: 0)
        public static let quick = Animation.spring(duration: 0.28, bounce: 0)
        public static let lively = Animation.spring(duration: 0.45, bounce: 0.18)
        public static let press = Animation.easeOut(duration: 0.1)
    }

    public enum Typeface {
        public static let display = Font.system(.largeTitle, design: .serif, weight: .regular)
        public static let title = Font.system(.title, design: .serif, weight: .regular)
        public static let heading = Font.system(.title2, design: .serif, weight: .regular)
        public static let subheading = Font.system(.title3, design: .serif, weight: .regular)
        public static let rowTitle = Font.body
        public static let rowDetail = Font.subheadline
        public static let eyebrow = Font.caption.weight(.semibold)
        public static let numeric = Font.subheadline.monospacedDigit()
    }
}

public struct Eyebrow: View {
    private let text: LocalizedStringKey

    public init(_ text: LocalizedStringKey) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(Theme.Typeface.eyebrow)
            .textCase(.uppercase)
            .tracking(1.4)
            .foregroundStyle(Theme.inkSoft)
    }
}

public struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    public init(scale: CGFloat = 0.97) {
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

extension View {
    /// For words that stand in a bar or a button and cannot push everything else away. They get smaller before anything is cut.
    func shrinksToFit(lines: Int = 1) -> some View {
        // Only a lack of width makes them smaller. Any height they need for their lines is theirs.
        lineLimit(lines).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
    }

    /// For names in lists and on pages. They go on in the next line, however long they are,
    /// and never give up a line to the picture above them.
    func wraps(_ alignment: TextAlignment = .leading) -> some View {
        multilineTextAlignment(alignment).fixedSize(horizontal: false, vertical: true)
    }
}

public struct CapsuleActionStyle: ButtonStyle {
    public enum Kind {
        case filled
        case outlined
    }

    let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    public init(_ kind: Kind) {
        self.kind = kind
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .shrinksToFit()
            .font(.subheadline.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, Theme.Space.standard)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(kind == .filled ? AnyShapeStyle(Theme.background) : AnyShapeStyle(Theme.ink))
            .background {
                if kind == .filled {
                    Capsule().fill(Theme.ink)
                } else {
                    Capsule().fill(Theme.hairline)
                    Capsule().inset(by: 1).fill(Theme.surface)
                }
            }
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

public struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 44

    public init(size: CGFloat = 44) {
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .frame(width: size, height: size)
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

public struct SectionHeader<Trailing: View>: View {
    private let title: LocalizedStringKey
    private let trailing: Trailing

    public init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.Typeface.heading)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Space.standard)
            trailing
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
        }
        .padding(.horizontal, Theme.Space.screen)
    }
}

public extension SectionHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.init(title) { EmptyView() }
    }
}

public struct Hairline: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

public struct PlayingBars: View {
    let isAnimating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isAnimating: Bool) {
        self.isAnimating = isAnimating
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isAnimating || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = isAnimating && !reduceMotion ? (sin(time * (5.2 + Double(index) * 1.7) + Double(index) * 1.3) + 1) / 2 : [0.5, 0.9, 0.35][index]
                    Capsule()
                        .frame(width: 3, height: 4 + 10 * phase)
                }
            }
            .frame(width: 16, height: 14, alignment: .bottom)
        }
        .foregroundStyle(Theme.accent)
        .accessibilityHidden(true)
    }
}
