import StrengthCore
import SwiftUI
import UIKit

/// Loads the rasterized design assets (see scripts/gen-assets.sh) from the app's resource bundle.
enum AppAsset {
    private static var cache: [String: UIImage] = [:]

    static func uiImage(_ name: String, folder: String) -> UIImage? {
        let key = "\(folder)/\(name)"
        if let hit = cache[key] { return hit }
        guard let url = Bundle.module.url(forResource: "\(name)@3x", withExtension: "png", subdirectory: "Resources/\(folder)"),
              let data = try? Data(contentsOf: url),
              let image = UIImage(data: data, scale: 3) else { return nil }
        cache[key] = image
        return image
    }

    /// A single-colour glyph from Design/icons, tinted like an SF Symbol.
    static func icon(_ name: String) -> Image {
        if let ui = uiImage(name, folder: "Icons") {
            return Image(uiImage: ui).renderingMode(.template)
        }
        return Image(systemName: "questionmark.square.dashed")
    }

    /// A full-colour image (badges, illustrations).
    static func artwork(_ name: String, folder: String = "Icons") -> Image? {
        uiImage(name, folder: folder).map { Image(uiImage: $0).renderingMode(.original) }
    }
}

/// Custom glyphs from the design set, sized to sit next to text like SF Symbols.
struct GlyphIcon: View {
    enum Name: String {
        case superset, supersetLink = "superset-link", strainGauge = "strain-gauge"
        case muscleFreshness = "muscle-freshness", prMedal = "pr-medal"
    }
    let name: Name
    @ScaledMetric private var size: CGFloat

    init(_ name: Name, size: CGFloat = 20) {
        self.name = name
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        AppAsset.icon(name.rawValue)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension SetType {
    /// Tinted badge artwork for non-working set types.
    var badgeArtwork: Image? {
        guard self != .working else { return nil }
        return AppAsset.artwork("badge-\(rawValue)-tinted")
    }
}

/// Empty-state illustration with a title and message.
struct EmptyStateView: View {
    let illustration: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            if let art = AppAsset.artwork(illustration, folder: "Illustrations") {
                art.resizable().scaledToFit().frame(maxWidth: 220)
                    .accessibilityHidden(true)
            }
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

// MARK: - Alternate app icons

struct AppIconChoice: Identifiable, Hashable {
    /// nil = primary icon.
    let iconName: String?
    let displayName: String
    let subtitle: String
    /// Base file name of the 60pt icon in the main bundle (e.g. "AppIcon-Dark60x60").
    let fileBase: String

    var id: String { iconName ?? "primary" }

    var preview: UIImage? { UIImage(named: fileBase) }

    /// Reads the icons declared under CFBundleIcons in Info.plist.
    static var all: [AppIconChoice] {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any] ?? [:]
        var out = [AppIconChoice(iconName: nil, displayName: "Plate S", subtitle: "Default", fileBase: "AppIcon60x60")]
        if let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let name = primary["StrengthDisplayName"] as? String {
            out[0] = AppIconChoice(iconName: nil, displayName: name,
                                   subtitle: primary["StrengthSubtitle"] as? String ?? "Default", fileBase: "AppIcon60x60")
        }
        let alternates = icons["CFBundleAlternateIcons"] as? [String: [String: Any]] ?? [:]
        for (key, dict) in alternates.sorted(by: { ($0.value["StrengthOrder"] as? Int ?? 99) < ($1.value["StrengthOrder"] as? Int ?? 99) }) {
            let files = dict["CFBundleIconFiles"] as? [String] ?? []
            out.append(AppIconChoice(
                iconName: key,
                displayName: dict["StrengthDisplayName"] as? String ?? key,
                subtitle: dict["StrengthSubtitle"] as? String ?? "",
                fileBase: files.first ?? key))
        }
        return out
    }
}

struct AppIconPicker: View {
    @Environment(AppModel.self) private var model
    @State private var current: String? = UIApplication.shared.alternateIconName
    @State private var choices = AppIconChoice.all

    private var rows: [[AppIconChoice]] {
        stride(from: 0, to: choices.count, by: 3).map { Array(choices[$0..<min($0 + 3, choices.count)]) }
    }

    var body: some View {
        // Plain Grid: lazy grids inside a Form row can leave cells undrawn.
        Grid(horizontalSpacing: 14, verticalSpacing: 16) {
          ForEach(rows, id: \.first!.id) { row in
           GridRow {
            ForEach(row) { choice in
                Button { select(choice) } label: {
                    VStack(spacing: 6) {
                        Group {
                            if let img = choice.preview {
                                Image(uiImage: img).resizable()
                            } else {
                                RoundedRectangle(cornerRadius: 14).fill(.quaternary)
                            }
                        }
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14.5, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14.5, style: .continuous)
                                .strokeBorder(current == choice.iconName ? Color.accentColor : Color.secondary.opacity(0.25),
                                              lineWidth: current == choice.iconName ? 3 : 0.5)
                        }
                        .scaleEffect(current == choice.iconName ? 1.0 : 0.94)
                        .animation(.spring(duration: 0.3, bounce: 0.4), value: current)
                        Text(choice.displayName)
                            .font(.caption.weight(current == choice.iconName ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if !choice.subtitle.isEmpty {
                            Text(choice.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(choice.displayName) app icon")
                .accessibilityAddTraits(current == choice.iconName ? .isSelected : [])
                .frame(maxWidth: .infinity)
            }
           }
          }
        }
        .padding(.vertical, 8)
        .sensoryFeedback(.selection, trigger: current)
    }

    private func select(_ choice: AppIconChoice) {
        guard choice.iconName != current, UIApplication.shared.supportsAlternateIcons else { return }
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(choice.iconName)
                current = choice.iconName
            } catch {
                model.errorMessage = "Couldn't change the app icon: \(error.localizedDescription)"
            }
        }
    }
}
