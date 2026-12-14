import StrengthCore
import SwiftUI

extension Freshness {
    var color: Color {
        switch self {
        case .noData: Color.secondary.opacity(0.25)
        case .recovered: .green
        case .fatigued: .orange
        case .depleted: .red
        }
    }
}

/// A body-map path scaled from its 100×200 design space into the frame.
private struct BodyPartShape: Shape {
    let path: Path
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / 100, rect.height / 200)
        return path.applying(CGAffineTransform(scaleX: s, y: s))
    }
}

/// Front and back body diagrams (Design/bodymap) coloured per muscle.
struct BodyMapView: View {
    let colorFor: (Muscle) -> Color
    var onTap: ((Muscle) -> Void)? = nil

    var body: some View {
        HStack(spacing: 16) {
            figure(BodyMapArt.front, label: "Front")
            figure(BodyMapArt.back, label: "Back")
        }
    }

    private func figure(_ parts: [BodyMapArt.Part], label: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                ForEach(Array(parts.enumerated()), id: \.element.id) { i, part in
                    if let muscle = part.muscle {
                        BodyPartShape(path: part.path)
                            .fill(colorFor(muscle))
                            .animation(.easeInOut(duration: 0.35), value: colorFor(muscle))
                            .contentShape(BodyPartShape(path: part.path))
                            .onTapGesture { onTap?(muscle) }
                            .allowsHitTesting(onTap != nil)
                            .boardReveal(i, step: 0.02)
                            .accessibilityHidden(true)
                    } else {
                        BodyPartShape(path: part.path).fill(Color.secondary.opacity(0.18))
                    }
                }
            }
            .aspectRatio(0.5, contentMode: .fit)
            .frame(maxWidth: .infinity)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Compact freshness card for the Workout tab.
struct FreshnessCard: View {
    let statuses: [MuscleStatus]

    var body: some View {
        let byMuscle = Dictionary(uniqueKeysWithValues: statuses.map { ($0.muscle, $0) })
        VStack(alignment: .leading, spacing: 10) {
            BodyMapView { byMuscle[$0]?.freshness.color ?? Freshness.noData.color }
                .frame(maxHeight: 180)
            FreshnessLegend()
            let tired = statuses.filter { $0.freshness == .depleted || $0.freshness == .fatigued }
                .sorted { $0.fatigueRatio > $1.fatigueRatio }
            Text(tired.isEmpty
                 ? "Everything is recovered."
                 : "Still recovering: " + tired.prefix(4).map(\.muscle.label).joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct FreshnessLegend: View {
    var body: some View {
        HStack(spacing: 12) {
            ForEach([Freshness.recovered, .fatigued, .depleted, .noData], id: \.self) { f in
                HStack(spacing: 4) {
                    Circle().fill(f.color).frame(width: 8, height: 8)
                    Text(f == .noData ? "No data" : f.label).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Full muscle view: freshness map plus 7-day load per muscle.
struct MuscleDetailView: View {
    @Environment(AppModel.self) private var model
    @State private var statuses: [MuscleStatus] = []
    @State private var mode = Mode.freshness
    @State private var selected: Muscle?

    enum Mode: String, CaseIterable, Identifiable {
        case freshness = "Freshness", load = "7-day load"
        var id: String { rawValue }
    }

    private var maxSets: Double { max(statuses.map(\.weeklySets).max() ?? 0, 1) }

    var body: some View {
        List {
            if !statuses.isEmpty,
               statuses.contains(where: { $0.freshness == .recovered }),
               !statuses.contains(where: { $0.freshness == .fatigued || $0.freshness == .depleted }) {
                Section {
                    EmptyStateView(
                        illustration: "empty-all-recovered",
                        title: "All recovered",
                        message: "No muscle is carrying fatigue right now. Train anything.")
                }
                .themedRow(model.palette)
            }

            Section {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                BodyMapView(colorFor: color, onTap: { selected = $0 })
                    .frame(maxHeight: 260)
                    .padding(.vertical, 6)
                if mode == .freshness {
                    FreshnessLegend()
                } else {
                    HStack(spacing: 6) {
                        Text("Less").font(.caption2).foregroundStyle(.secondary)
                        LinearGradient(colors: [model.palette.heat.opacity(0.15), model.palette.heat], startPoint: .leading, endPoint: .trailing)
                            .frame(height: 8).clipShape(Capsule())
                        Text("More").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(mode == .freshness
                     ? "Fatigue builds with hard sets (failure sets and high session RPE count more) and fades over ~2–3 days. Each muscle is compared to its own typical workout; it needs 3 sessions in the last 6 weeks to calibrate."
                     : "Hard sets in the last 7 days. Primary muscles count a full set, secondary muscles half. Tap a muscle for details.")
            }
            .themedRow(model.palette)

            Section("Muscles") {
                ForEach(sorted) { s in
                    MuscleRow(status: s, maxSets: maxSets, highlighted: s.muscle == selected)
                }
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle("Muscles")
        .task(id: "\(model.revision)|\(model.unit.rawValue)") {
            statuses = model.read { try model.db.muscleStatuses(unit: model.unit) } ?? []
        }
    }

    private var sorted: [MuscleStatus] {
        switch mode {
        case .freshness: statuses.sorted { $0.fatigueRatio > $1.fatigueRatio }
        case .load: statuses.sorted { $0.weeklySets > $1.weeklySets }
        }
    }

    private func color(_ muscle: Muscle) -> Color {
        guard let s = statuses.first(where: { $0.muscle == muscle }) else { return Freshness.noData.color }
        switch mode {
        case .freshness:
            return s.freshness.color.opacity(muscle == selected ? 1 : 0.85)
        case .load:
            guard s.weeklySets > 0 else { return Freshness.noData.color }
            return model.palette.heat.opacity(0.2 + 0.8 * s.weeklySets / maxSets)
        }
    }
}

private struct MuscleRow: View {
    @Environment(AppModel.self) private var model
    let status: MuscleStatus
    let maxSets: Double
    let highlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Circle().fill(status.freshness.color).frame(width: 10, height: 10)
                Text(status.muscle.label).font(.headline)
                if status.calibrating && status.freshness != .noData {
                    Text("Calibrating").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text(status.freshness.label).font(.caption.bold()).foregroundStyle(status.freshness == .noData ? .secondary : status.freshness.color)
            }
            HStack(spacing: 8) {
                ProgressView(value: min(status.weeklySets, maxSets), total: maxSets)
                    .tint(model.palette.heat)
                Text("\(Fmt.weight((status.weeklySets * 2).rounded() / 2)) sets")
                    .font(.caption.monospacedDigit())
                    .frame(width: 60, alignment: .trailing)
            }
            HStack {
                if let last = status.lastTrained {
                    Text("Last trained \(last.formatted(.relative(presentation: .named)))")
                }
                Spacer()
                if status.typicalWeeklySets > 0 {
                    Text("Typical: \(Fmt.weight((status.typicalWeeklySets * 2).rounded() / 2)) sets/wk")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if status.weeklyVolume > 0 {
                Text("\(Fmt.volume(status.weeklyVolume)) \(model.unit.rawValue) this week")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(highlighted ? Color.accentColor.opacity(0.12) : (model.palette.card ?? Color(.secondarySystemGroupedBackground)))
    }
}
