import SwiftUI

enum AccentChoice: String, CaseIterable, Identifiable {
    case blue, red, orange, green, purple, pink
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .blue: .blue
        case .red: .red
        case .orange: .orange
        case .green: .green
        case .purple: .purple
        case .pink: .pink
        }
    }
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum FontSizeChoice: String, CaseIterable, Identifiable {
    case system, small, large, xLarge, xxLarge
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .small: "Small"
        case .large: "Default"
        case .xLarge: "Large"
        case .xxLarge: "Extra Large"
        }
    }
    var size: DynamicTypeSize? {
        switch self {
        case .system: nil
        case .small: .small
        case .large: .large
        case .xLarge: .xLarge
        case .xxLarge: .xxLarge
        }
    }
}

struct Palette {
    var accent: Color
    /// nil = use the system grouped background.
    var background: Color?
    var card: Color?
    /// Forced color scheme for themes that only make sense in one mode.
    var scheme: ColorScheme?
    /// Base hue for heatmap cells.
    var heat: Color

    func heatColor(level: Int) -> Color {
        switch level {
        case 0: Color.secondary.opacity(0.15)
        case 1: heat.opacity(0.30)
        case 2: heat.opacity(0.48)
        case 3: heat.opacity(0.66)
        case 4: heat.opacity(0.83)
        default: heat
        }
    }
}

enum ThemePreset: String, CaseIterable, Identifiable {
    case standard, oled, chalk, iron
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: "Default"
        case .oled: "OLED Black"
        case .chalk: "Chalk"
        case .iron: "Iron"
        }
    }

    func palette(accent: Color) -> Palette {
        switch self {
        case .standard:
            Palette(accent: accent, background: nil, card: nil, scheme: nil, heat: accent)
        case .oled:
            Palette(accent: accent, background: .black, card: Color(white: 0.09), scheme: .dark, heat: accent)
        case .chalk:
            Palette(
                accent: accent,
                background: Color(red: 0.96, green: 0.95, blue: 0.92),
                card: Color(red: 1.0, green: 0.99, blue: 0.97),
                scheme: .light,
                heat: accent)
        case .iron:
            Palette(
                accent: accent,
                background: Color(red: 0.11, green: 0.12, blue: 0.14),
                card: Color(red: 0.17, green: 0.18, blue: 0.21),
                scheme: .dark,
                heat: accent)
        }
    }
}

extension View {
    /// Applies the theme's background to a List/Form.
    func themedList(_ palette: Palette) -> some View {
        modifier(ThemedList(palette: palette))
    }

    func themedRow(_ palette: Palette) -> some View {
        listRowBackground(palette.card)
    }
}

private struct ThemedList: ViewModifier {
    let palette: Palette
    @Environment(\.tabBarClearance) private var clearance
    func body(content: Content) -> some View {
        Group {
            if let bg = palette.background {
                content.scrollContentBackground(.hidden).background(bg)
            } else {
                content
            }
        }
        // Lists on the tab pages get extra room at the bottom so their last rows scroll clear of
        // the floating tab bar. Sheets reset this to 0 (see appChrome).
        .contentMargins(.bottom, clearance, for: .scrollContent)
    }
}

extension EnvironmentValues {
    /// Extra bottom scroll space for content shown under the floating tab bar.
    @Entry var tabBarClearance: CGFloat = 0
}
