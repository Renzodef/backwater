import BackwaterKit
import SwiftUI

extension Equalizer.Preset {
    var title: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .moreBass: "More bass"
        case .lessBass: "Less bass"
        case .voice: "Clear voices"
        case .bright: "Bright"
        case .warm: "Warm"
        case .quiet: "Quiet listening"
        case .custom: "Custom"
        }
    }
}

struct EqualizerSettings: View {
    @Environment(AppModel.self) private var model
    @State private var isMoving = false

    private var presets: [Equalizer.Preset] {
        Equalizer.Preset.allCases.filter { $0 != .custom || model.preferences.equalizer.custom.contains { abs($0) >= 0.05 } }
    }

    var body: some View {
        let equalizer = model.preferences.equalizer
        VStack(spacing: 0) {
            EqualizerBands(gains: equalizer.gains, isMoving: $isMoving) { gain, band in
                var changed = model.preferences.equalizer
                changed.setGain(gain, at: band)
                model.setEqualizer(changed)
            }
            .frame(height: 260)
            .padding(.horizontal, Theme.Space.screen)
            .padding(.top, Theme.Space.standard)
            Form {
                Section {
                    ForEach(presets, id: \.self) { preset in
                        Button {
                            var changed = equalizer
                            changed.preset = preset
                            withAnimation(Theme.Motion.settle) { model.setEqualizer(changed) }
                        } label: {
                            HStack {
                                Text(preset.title).foregroundStyle(Theme.ink)
                                Spacer()
                                if preset == equalizer.preset {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(preset == equalizer.preset ? .isSelected : [])
                    }
                } footer: {
                    Text("Drag a band up or down to make your own. Everything gets a little quieter when a band is raised, so that nothing distorts.")
                }
            }
        }
        .settingsForm(title: "Equalizer")
        // Pulling a band down must not pull the page down.
        .interactiveDismissDisabled(isMoving)
    }
}

/// Ten bands on one line that is pulled up and down.
struct EqualizerBands: View {
    let gains: [Double]
    @Binding var isMoving: Bool
    let onChange: (Double, Int) -> Void

    @State private var band: Int?
    /// The gain of the band when it was touched.
    @State private var grabbed: Double?

    init(gains: [Double], isMoving: Binding<Bool>, onChange: @escaping (Double, Int) -> Void) {
        self.gains = gains
        _isMoving = isMoving
        self.onChange = onChange
    }

    private static let labelHeight: CGFloat = 24
    private static let knob: CGFloat = 18

    static func name(of band: Int) -> String {
        let frequency = Equalizer.frequencies[band]
        return frequency < 1000 ? "\(Int(frequency.rounded()))" : "\(Int(frequency / 1000))K"
    }

    private static func decibels(_ gain: Double) -> String {
        gain.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false))) + " dB"
    }

    var body: some View {
        GeometryReader { geometry in
            let plot = CGRect(x: 0, y: Self.labelHeight, width: geometry.size.width, height: max(1, geometry.size.height - 2 * Self.labelHeight))
            let step = plot.width / CGFloat(gains.count)
            let points = gains.enumerated().map { index, gain in
                CGPoint(x: step * (CGFloat(index) + 0.5), y: plot.midY - CGFloat(gain / Equalizer.range.upperBound) * (plot.height - Self.knob) / 2)
            }
            ZStack(alignment: .topLeading) {
                ForEach(points.indices, id: \.self) { index in
                    Capsule()
                        .fill(Theme.raised)
                        .frame(width: 4, height: plot.height)
                        .position(x: points[index].x, y: plot.midY)
                }
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: plot.width, height: 1)
                    .position(x: plot.midX, y: plot.midY)
                Curve(points: AnimatablePoints(points))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                ForEach(points.indices, id: \.self) { index in
                    Circle()
                        .fill(Theme.surface)
                        .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 2.5))
                        .frame(width: Self.knob, height: Self.knob)
                        .scaleEffect(band == index ? 1.35 : 1)
                        .position(points[index])
                        .animation(Theme.Motion.settle, value: band)
                    Text(verbatim: Self.name(of: index))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(band == index ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSoft))
                        .fixedSize()
                        .position(x: points[index].x, y: geometry.size.height - Self.labelHeight / 2 + 2)
                }
                if let band {
                    Text(verbatim: Self.decibels(gains[band]))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                        .fixedSize()
                        .position(x: min(max(points[band].x, 24), plot.width - 24), y: Self.labelHeight / 2 - 2)
                }
            }
            .contentShape(.rect)
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let index = band ?? min(max(Int(drag.startLocation.x / step), 0), gains.count - 1)
                        if band == nil {
                            band = index
                            isMoving = true
                        }
                        // The knob keeps its distance from the finger, so touching it does not move it.
                        let start = grabbed ?? gains[index]
                        if grabbed == nil { grabbed = start }
                        let raw = start - Double(drag.translation.height / ((plot.height - Self.knob) / 2)) * Equalizer.range.upperBound
                        let gain = abs(raw) < 0.5 ? 0 : (raw * 2).rounded() / 2
                        let limited = min(max(gain, Equalizer.range.lowerBound), Equalizer.range.upperBound)
                        if limited != gains[index] { onChange(limited, index) }
                    }
                    .onEnded { _ in
                        band = nil
                        grabbed = nil
                        isMoving = false
                    }
            )
        }
        .sensoryFeedback(.selection, trigger: gains) { old, new in band != nil && zip(old, new).contains { $0 != $1 && $1 == 0 } }
        .accessibilityElement(children: .ignore)
        .accessibilityChildren {
            ForEach(gains.indices, id: \.self) { index in
                Color.clear
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: Equalizer.frequencies[index] < 1000 ? "\(Int(Equalizer.frequencies[index].rounded())) Hz" : "\(Int(Equalizer.frequencies[index] / 1000)) kHz"))
                    .accessibilityValue(Text(verbatim: Self.decibels(gains[index])))
                    .accessibilityAdjustableAction { direction in
                        onChange(min(max(gains[index] + (direction == .increment ? 1 : -1), Equalizer.range.lowerBound), Equalizer.range.upperBound), index)
                    }
            }
        }
    }
    private struct AnimatablePoints: VectorArithmetic {
        var values: [CGFloat]

        init(_ points: [CGPoint]) { values = points.flatMap { [$0.x, $0.y] } }
        private init(values: [CGFloat]) { self.values = values }

        static var zero: AnimatablePoints { AnimatablePoints(values: []) }
        var points: [CGPoint] { stride(from: 0, to: values.count - 1, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) } }
        var magnitudeSquared: Double { values.reduce(0) { $0 + Double($1 * $1) } }

        mutating func scale(by factor: Double) { values = values.map { $0 * factor } }
        static func + (left: Self, right: Self) -> Self { combine(left, right, +) }
        static func - (left: Self, right: Self) -> Self { combine(left, right, -) }

        private static func combine(_ left: Self, _ right: Self, _ operation: (CGFloat, CGFloat) -> CGFloat) -> Self {
            let count = max(left.values.count, right.values.count)
            return Self(values: (0..<count).map { operation($0 < left.values.count ? left.values[$0] : 0, $0 < right.values.count ? right.values[$0] : 0) })
        }
    }

    private struct Curve: Shape {
        var points: AnimatablePoints

        var animatableData: AnimatablePoints {
            get { points }
            set { points = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let points = points.points
            return Path { path in
                guard let first = points.first else { return }
                path.move(to: first)
                for (from, to) in zip(points, points.dropFirst()) {
                    let middle = (from.x + to.x) / 2
                    path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
                }
            }
        }
    }
}
