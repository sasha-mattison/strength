import StrengthCore
import SwiftUI

// Meet Board: the visual world borrowed from a powerlifting meet — the attempt board's
// numerals, the three judges' lights, and calibrated plate colours. It only supplies type,
// two colour roles and the judges'-lights signature; layout and controls stay stock iOS.

// MARK: - Type

extension Font {
    /// Attempt-board numerals: bold, condensed, fixed-width digits.
    static func board(_ style: Font.TextStyle, weight: Font.Weight = .bold) -> Font {
        .system(style, weight: weight).width(.condensed).monospacedDigit()
    }
}

/// Small uppercase board caption (column heads, stat labels).
struct BoardCaption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .tracking(0.8)
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Plate colours

enum PlateColor {
    /// Heaviest plate per side on a standard bar, in competition colours. nil when the bar is
    /// empty or lighter than the smallest coloured plate.
    static func color(weight: Double, unit: WeightUnit) -> Color? {
        let bar: Double = unit == .lb ? 45 : 20
        let plates: [(Double, Color)] = unit == .lb
            ? [(45, .blue), (35, .yellow), (25, .green), (10, Color(white: 0.85))]
            : [(25, .red), (20, .blue), (15, .yellow), (10, .green), (5, Color(white: 0.85))]
        let perSide = (weight - bar) / 2
        return plates.first(where: { perSide + 0.001 >= $0.0 })?.1
    }
}

/// Thin vertical plate-colour tick shown at the leading edge of a barbell weight cell.
struct PlateTick: View {
    let color: Color?
    var body: some View {
        Capsule()
            .fill(color ?? .clear)
            .frame(width: 3, height: 18)
            .animation(.easeOut(duration: 0.2), value: color)
            .accessibilityHidden(true)
    }
}

// MARK: - Judges' lights

/// Three judges' lights. Off: three hollow rings. On: three white lights on a black
/// light-box, switching on left to right like a meet's lights.
struct JudgeLights: View {
    let lit: Bool
    var size: CGFloat = 7
    var gold = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: size * 0.6) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(lit ? lightColor : Color.clear)
                    .overlay { Circle().strokeBorder(lit ? Color.clear : Color.secondary.opacity(0.6), lineWidth: 1.2) }
                    .frame(width: size, height: size)
                    .scaleEffect(lit || reduceMotion ? 1 : 0.8)
                    .animation(reduceMotion ? .easeOut(duration: 0.15)
                               : .spring(duration: 0.28, bounce: 0.45).delay(lit ? Double(i) * 0.07 : 0),
                               value: lit)
            }
        }
        .padding(.horizontal, size * 0.9)
        .padding(.vertical, size * 0.7)
        .background {
            Capsule().fill(lit ? Color.black : Color.secondary.opacity(0.12))
                .animation(.easeOut(duration: 0.15), value: lit)
        }
    }

    private var lightColor: Color { gold ? Color(red: 1, green: 0.8, blue: 0.2) : .white }
}

// MARK: - Good-lift (PR) banner

struct GoodLiftBanner: View {
    let text: String
    @State private var on = false

    var body: some View {
        HStack(spacing: 10) {
            JudgeLights(lit: on, size: 8, gold: true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Good lift").font(.caption2.weight(.semibold)).tracking(0.8).textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.7))
                Text(text).font(.subheadline.bold()).foregroundStyle(.white)
            }
            GlyphIcon(.prMedal, size: 22).foregroundStyle(Color(red: 1, green: 0.8, blue: 0.2))
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 8)
        .background(Color.black, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
        .onAppear { on = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Personal record: \(text)")
    }
}

// MARK: - Reveal helpers

extension EnvironmentValues {
    /// Bumped each time the user switches to a tab; reveal animations inside it replay.
    @Entry var revealEpoch: Int = 0
}

/// Hides instantly, then plays `show` on the next frame (so the animation has a start state).
@MainActor
func replay(hide: () -> Void, show: @escaping @MainActor () -> Void) {
    var t = Transaction()
    t.disablesAnimations = true
    withTransaction(t, hide)
    DispatchQueue.main.async { show() }
}

/// Tab entrance: content rises and fades in each time its tab is selected.
struct TabEntrance: ViewModifier {
    let epoch: Int
    @State private var shown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0.5)
            .onChange(of: epoch) {
                replay(hide: { shown = false }) {
                    withAnimation(.easeOut(duration: 0.2)) { shown = true }
                }
            }
    }
}

/// Fades and lifts content in once, with an optional stagger index. Reduce Motion: plain fade.
struct BoardReveal: ViewModifier {
    let index: Int
    var step: Double = 0.06
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.revealEpoch) private var epoch

    func body(content: Content) -> some View {
        // Never fully hidden: replays start from a dimmed state so the screen never looks unrendered.
        content
            .opacity(shown ? 1 : 0.3)
            .onAppear(perform: play)
            .onChange(of: epoch) { replay(hide: { shown = false }, show: play) }
    }

    private func play() {
        withAnimation(.easeOut(duration: reduceMotion ? 0.15 : 0.28).delay(reduceMotion ? 0 : min(Double(index) * step, 0.25))) {
            shown = true
        }
    }
}

extension View {
    func boardReveal(_ index: Int = 0, step: Double = 0.06) -> some View {
        modifier(BoardReveal(index: index, step: step))
    }
}

/// A number that counts up from zero on appear (numeric content transition).
struct CountUpText: View {
    let value: Double
    let format: (Double) -> String
    var font: Font = .board(.title2)
    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.revealEpoch) private var epoch

    var body: some View {
        Text(format(shown))
            .font(font)
            .contentTransition(.numericText(value: shown))
            .onAppear(perform: play)
            .onChange(of: epoch) { replay(hide: { shown = 0 }, show: play) }
            .onChange(of: value) { _, new in withAnimation(.smooth) { shown = new } }
            .accessibilityLabel(format(value))
    }

    private func play() {
        if reduceMotion { shown = value; return }
        withAnimation(.smooth(duration: 0.7).delay(0.15)) { shown = value }
    }
}
