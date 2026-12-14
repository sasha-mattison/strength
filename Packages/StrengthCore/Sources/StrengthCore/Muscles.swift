import Foundation

/// The 17 muscle groups used by the exercise library.
public enum Muscle: String, CaseIterable, Identifiable, Hashable, Sendable {
    case abdominals, abductors, adductors, biceps, calves, chest, forearms, glutes, hamstrings
    case lats, lowerBack = "lower back", middleBack = "middle back", neck, quadriceps, shoulders, traps, triceps

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public struct MuscleVolume: Identifiable, Hashable, Sendable {
    public var id: Muscle { muscle }
    public var muscle: Muscle
    public var volume: Double
}

public enum Freshness: String, Hashable, Sendable {
    /// Not trained in the lookback window.
    case noData
    case recovered, fatigued, depleted

    public var label: String {
        switch self {
        case .noData: "No recent data"
        case .recovered: "Recovered"
        case .fatigued: "Fatigued"
        case .depleted: "Depleted"
        }
    }
}

public struct MuscleStatus: Identifiable, Hashable, Sendable {
    public var id: Muscle { muscle }
    public var muscle: Muscle
    public var freshness: Freshness
    /// Remaining fatigue relative to this muscle's typical workout (1.0 = just finished a typical session).
    public var fatigueRatio: Double
    /// Fewer than `MuscleModel.calibrationSessions` sessions in the lookback window.
    public var calibrating: Bool
    public var lastTrained: Date?
    /// Hard sets in the last 7 days (primary = 1, secondary = 0.5).
    public var weeklySets: Double
    /// Volume in the last 7 days attributed to this muscle (display unit).
    public var weeklyVolume: Double
    /// Average weekly hard sets over the previous 4 weeks, for comparison.
    public var typicalWeeklySets: Double
}

/// One completed set with the context the muscle model needs.
public struct MuscleSetInput: Sendable {
    public var set: SetEntry
    public var exercise: Exercise
    public var sessionDate: Date
    public var sessionRPE: Int?

    public init(set: SetEntry, exercise: Exercise, sessionDate: Date, sessionRPE: Int?) {
        self.set = set; self.exercise = exercise; self.sessionDate = sessionDate; self.sessionRPE = sessionRPE
    }
}

/// Our own model (not Bevel's): fatigue is counted in "hard sets", scaled by set type and session
/// RPE, split onto primary (1.0) and secondary (0.5) muscles, and decays with a 24 h half-life.
/// Each muscle's fatigue is compared with its own typical session (median over the lookback).
public enum MuscleModel {
    public static let halfLifeHours = 24.0
    public static let lookbackDays = 42
    public static let calibrationSessions = 3
    static let defaultBaseline = 6.0

    /// Stimulus of one set, before splitting onto muscles.
    public static func stimulus(_ set: SetEntry, sessionRPE: Int?) -> Double {
        guard set.isHard else { return 0 }
        let typeFactor: Double = switch set.setType {
        case .failure: 1.25
        case .drop: 0.75
        default: 1.0
        }
        let rpeFactor = sessionRPE.map { min(max(Double($0), 1), 10) / 7.5 } ?? 1.0
        return typeFactor * rpeFactor
    }

    /// Muscle → share of a set's stimulus.
    public static func shares(for exercise: Exercise) -> [Muscle: Double] {
        var out: [Muscle: Double] = [:]
        for m in exercise.primaryMuscles.compactMap(Muscle.init(rawValue:)) { out[m, default: 0] = max(out[m] ?? 0, 1.0) }
        for m in exercise.secondaryMuscles.compactMap(Muscle.init(rawValue:)) where out[m] == nil { out[m] = 0.5 }
        return out
    }

    /// Volume split across muscles in proportion to their shares (so it sums to the set's volume).
    public static func volumeShares(for exercise: Exercise) -> [Muscle: Double] {
        let s = shares(for: exercise)
        let total = s.values.reduce(0, +)
        guard total > 0 else { return [:] }
        return s.mapValues { $0 / total }
    }

    public static func statuses(
        inputs: [MuscleSetInput], unit: WeightUnit, now: Date = .now, calendar: Calendar = .current
    ) -> [MuscleStatus] {
        let lookbackStart = now.addingTimeInterval(-Double(lookbackDays) * 86_400)
        let weekStart = now.addingTimeInterval(-7 * 86_400)
        let monthStart = now.addingTimeInterval(-35 * 86_400)

        var fatigue: [Muscle: Double] = [:]
        var perSession: [Muscle: [Date: Double]] = [:]
        var lastTrained: [Muscle: Date] = [:]
        var weeklySets: [Muscle: Double] = [:]
        var weeklyVolume: [Muscle: Double] = [:]
        var priorSets: [Muscle: Double] = [:]

        for input in inputs where input.set.isHard && input.sessionDate >= lookbackStart && input.sessionDate <= now {
            let stim = stimulus(input.set, sessionRPE: input.sessionRPE)
            let hoursAgo = now.timeIntervalSince(input.sessionDate) / 3600
            let decay = pow(0.5, hoursAgo / halfLifeHours)
            let vol = Calc.volume(input.set, exercise: input.exercise, in: unit)
            let volShares = volumeShares(for: input.exercise)
            for (muscle, share) in shares(for: input.exercise) {
                fatigue[muscle, default: 0] += stim * share * decay
                perSession[muscle, default: [:]][input.sessionDate, default: 0] += stim * share
                lastTrained[muscle] = max(lastTrained[muscle] ?? .distantPast, input.sessionDate)
                if input.sessionDate >= weekStart {
                    weeklySets[muscle, default: 0] += share
                    weeklyVolume[muscle, default: 0] += vol * (volShares[muscle] ?? 0)
                } else if input.sessionDate >= monthStart {
                    priorSets[muscle, default: 0] += share
                }
            }
        }

        return Muscle.allCases.map { muscle in
            let sessions = Array((perSession[muscle] ?? [:]).values)
            guard !sessions.isEmpty else {
                return MuscleStatus(muscle: muscle, freshness: .noData, fatigueRatio: 0, calibrating: true,
                                    lastTrained: nil, weeklySets: 0, weeklyVolume: 0, typicalWeeklySets: 0)
            }
            let calibrating = sessions.count < calibrationSessions
            let baseline = calibrating ? max(median(sessions), defaultBaseline) : median(sessions)
            let ratio = (fatigue[muscle] ?? 0) / max(baseline, 0.5)
            let state: Freshness = ratio >= 0.75 ? .depleted : ratio >= 0.3 ? .fatigued : .recovered
            return MuscleStatus(
                muscle: muscle, freshness: state, fatigueRatio: ratio, calibrating: calibrating,
                lastTrained: lastTrained[muscle], weeklySets: weeklySets[muscle] ?? 0,
                weeklyVolume: weeklyVolume[muscle] ?? 0, typicalWeeklySets: (priorSets[muscle] ?? 0) / 4)
        }
    }

    /// Volume per muscle for one workout (for the summary): the set's volume is split across muscles.
    public static func volumeByMuscle(sets: [SetEntry], exercises: [String: Exercise], unit: WeightUnit) -> [MuscleVolume] {
        var out: [Muscle: Double] = [:]
        for set in sets where set.isHard {
            guard let ex = exercises[set.exerciseId] else { continue }
            let v = Calc.volume(set, exercise: ex, in: unit)
            for (m, share) in volumeShares(for: ex) { out[m, default: 0] += v * share }
        }
        return out.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map { MuscleVolume(muscle: $0.key, volume: $0.value) }
    }

    /// Workout strain on a 0–100 scale: saturating function of total stimulus (≈20 hard sets at RPE 7.5 → 63).
    public static func strain(sets: [SetEntry], rpe: Int?) -> Int {
        let total = sets.reduce(0) { $0 + stimulus($1, sessionRPE: rpe) }
        return Int((100 * (1 - exp(-total / 20))).rounded())
    }

    /// Starting point for the RPE prompt: 7, plus up to 2 for the share of sets taken to failure.
    public static func estimatedRPE(sets: [SetEntry]) -> Int {
        let hard = sets.filter(\.isHard)
        guard !hard.isEmpty else { return 6 }
        let failureShare = Double(hard.filter { $0.setType == .failure }.count) / Double(hard.count)
        return min(10, Int((7 + failureShare * 2 + (hard.count >= 20 ? 1 : 0)).rounded()))
    }

    static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
