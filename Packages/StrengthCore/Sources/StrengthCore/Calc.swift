import Foundation

public struct PRFlags: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let heaviest = PRFlags(rawValue: 1 << 0)
    public static let e1RM = PRFlags(rawValue: 1 << 1)
    public static let reps = PRFlags(rawValue: 1 << 2)

    public var labels: [String] {
        var out: [String] = []
        if contains(.heaviest) { out.append("Weight PR") }
        if contains(.e1RM) { out.append("e1RM PR") }
        if contains(.reps) { out.append("Rep PR") }
        return out
    }
}

public struct ProgressionSuggestion: Hashable, Sendable {
    public var weight: Double
    public var unit: WeightUnit
    /// True when every working set last time reached the rep target.
    public var increased: Bool
}

public struct ExerciseVolume: Identifiable, Hashable, Sendable {
    public var id: String { exerciseId }
    public var exerciseId: String
    public var name: String
    public var volume: Double
    public var sets: Int
}

public struct StatsSummary: Hashable, Sendable {
    public var totalVolume: Double = 0
    public var workouts: Int = 0
    public var sets: Int = 0
    public var reps: Int = 0
    public var duration: TimeInterval = 0
    public var perExercise: [ExerciseVolume] = []
    public var currentWeekStreak: Int = 0
    public var longestWeekStreak: Int = 0

    public init() {}
}

public enum Calc {
    static let epsilon = 0.001

    /// Volume contributed by one set: completed working/failure/drop sets only, ×2 for `countDouble`
    /// exercises; bodyweight exercises count only added load (which is what's logged).
    public static func volume(_ set: SetEntry, exercise: Exercise?, in unit: WeightUnit) -> Double {
        guard set.isHard else { return 0 }
        let multiplier = (exercise?.countDouble ?? false) ? 2.0 : 1.0
        return set.weight(in: unit) * Double(set.reps) * multiplier
    }

    /// Epley estimated one-rep max.
    public static func e1RM(weight: Double, reps: Int) -> Double {
        guard reps > 0 else { return 0 }
        if reps == 1 { return weight }
        return weight * (1 + Double(reps) / 30)
    }

    /// PRs set by `set` compared with all `prior` sets of the same exercise.
    /// No PRs are flagged for the very first working set ever logged.
    public static func prs(for set: SetEntry, prior: [SetEntry]) -> PRFlags {
        guard set.isHard else { return [] }
        let history = prior.filter { $0.isHard && $0.id != set.id }
        guard !history.isEmpty else { return [] }

        let w = set.weight(in: .lb)
        var flags: PRFlags = []
        let maxWeight = history.map { $0.weight(in: .lb) }.max()!
        if w > maxWeight + epsilon { flags.insert(.heaviest) }

        let maxE1RM = history.map { e1RM(weight: $0.weight(in: .lb), reps: $0.reps) }.max()!
        if e1RM(weight: w, reps: set.reps) > maxE1RM + epsilon { flags.insert(.e1RM) }

        let atOrAbove = history.filter { $0.weight(in: .lb) >= w - epsilon }
        if let best = atOrAbove.map(\.reps).max(), set.reps > best { flags.insert(.reps) }
        return flags
    }

    /// Double progression: if every working set last session hit the rep target, add the increment
    /// to the top working weight; otherwise repeat the top weight.
    public static func suggestion(lastWorking: [SetEntry], exercise: Exercise) -> ProgressionSuggestion? {
        let working = lastWorking.filter {
            $0.completed && $0.reps > 0 && ($0.setType == .working || $0.setType == .failure)
        }
        guard let top = working.max(by: { $0.weight(in: .lb) < $1.weight(in: .lb) }) else { return nil }
        let hitAll = working.allSatisfy { $0.reps >= exercise.repTarget }
        guard hitAll else { return ProgressionSuggestion(weight: top.weight, unit: top.unit, increased: false) }
        var inc = exercise.incrementUnit.convert(exercise.increment, to: top.unit)
        if exercise.incrementUnit != top.unit { inc = (inc * 4).rounded() / 4 }
        return ProgressionSuggestion(weight: top.weight + inc, unit: top.unit, increased: true)
    }

    // MARK: Heatmap

    /// Four cut points (20/40/60/80th percentile, nearest-rank) of the user's training-day volumes.
    public static func heatThresholds(_ volumes: [Double]) -> [Double] {
        let sorted = volumes.sorted()
        guard !sorted.isEmpty else { return [] }
        return [0.2, 0.4, 0.6, 0.8].map { p in
            let rank = max(1, Int((Double(sorted.count) * p).rounded(.up)))
            return sorted[min(rank, sorted.count) - 1]
        }
    }

    /// 0 = no workout; 1…5 = intensity relative to the user's own history.
    public static func heatLevel(volume: Double?, thresholds: [Double]) -> Int {
        guard let volume else { return 0 }
        return 1 + thresholds.filter { volume > $0 + epsilon }.count
    }

    /// Volume per calendar day (keyed by start of day), for every day with a completed session.
    public static func dailyVolumes(
        sessions: [WorkoutSession], sets: [SetEntry], exercises: [String: Exercise],
        unit: WeightUnit, calendar: Calendar = .current
    ) -> [Date: Double] {
        let sessionDay = Dictionary(uniqueKeysWithValues: sessions.compactMap { s in
            s.id.map { ($0, calendar.startOfDay(for: s.startedAt)) }
        })
        var out: [Date: Double] = [:]
        for day in sessionDay.values { out[day] = 0 }
        for set in sets {
            guard let day = sessionDay[set.sessionId] else { continue }
            out[day, default: 0] += volume(set, exercise: exercises[set.exerciseId], in: unit)
        }
        return out
    }

    // MARK: Streaks

    /// Weekly streaks: consecutive calendar weeks with at least one workout. The current streak
    /// stays alive through the current week even if no workout has happened yet this week.
    public static func weeklyStreaks(dates: [Date], now: Date, calendar: Calendar = .current) -> (current: Int, longest: Int) {
        func weekStart(_ d: Date) -> Date { calendar.dateInterval(of: .weekOfYear, for: d)!.start }
        func prevWeek(_ d: Date) -> Date { weekStart(calendar.date(byAdding: .day, value: -7, to: d)!) }

        let weeks = Set(dates.map(weekStart))
        guard !weeks.isEmpty else { return (0, 0) }

        var longest = 0
        for week in weeks where !weeks.contains(prevWeek(week)) {
            var length = 1
            var cursor = week
            while true {
                let next = weekStart(calendar.date(byAdding: .day, value: 7, to: cursor)!)
                guard weeks.contains(next) else { break }
                length += 1
                cursor = next
            }
            longest = max(longest, length)
        }

        var cursor = weekStart(now)
        if !weeks.contains(cursor) { cursor = prevWeek(cursor) }
        var current = 0
        while weeks.contains(cursor) {
            current += 1
            cursor = prevWeek(cursor)
        }
        return (current, longest)
    }

    // MARK: Stats

    public static func summarize(
        sessions: [WorkoutSession], sets: [SetEntry], exercises: [String: Exercise],
        unit: WeightUnit, allSessionDates: [Date], now: Date = .now, calendar: Calendar = .current
    ) -> StatsSummary {
        var summary = StatsSummary()
        let completed = sessions.filter { $0.endedAt != nil }
        let ids = Set(completed.compactMap(\.id))
        summary.workouts = completed.count
        summary.duration = completed.compactMap(\.duration).reduce(0, +)

        var perExercise: [String: ExerciseVolume] = [:]
        for set in sets where ids.contains(set.sessionId) && set.isHard {
            let ex = exercises[set.exerciseId]
            let v = volume(set, exercise: ex, in: unit)
            summary.totalVolume += v
            summary.sets += 1
            summary.reps += set.reps
            var entry = perExercise[set.exerciseId]
                ?? ExerciseVolume(exerciseId: set.exerciseId, name: ex?.name ?? set.exerciseId, volume: 0, sets: 0)
            entry.volume += v
            entry.sets += 1
            perExercise[set.exerciseId] = entry
        }
        summary.perExercise = perExercise.values.sorted { $0.volume > $1.volume }

        let streaks = weeklyStreaks(dates: allSessionDates, now: now, calendar: calendar)
        summary.currentWeekStreak = streaks.current
        summary.longestWeekStreak = streaks.longest
        return summary
    }
}

// MARK: - Input limits

/// Bounds for user-entered numbers. Everything written to the database passes through these.
public enum Input {
    public static let maxWeight: Double = 5000
    public static let maxReps = 1000
    public static let maxIncrement: Double = 1000

    /// "135", "137,5" → 135 / 137.5; nil for empty, non-numeric, non-finite or out-of-range text.
    public static func weight(_ text: String) -> Double? {
        guard let v = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              v.isFinite, v >= 0, v <= maxWeight else { return nil }
        return v
    }

    public static func reps(_ text: String) -> Int? {
        guard let v = Int(text.trimmingCharacters(in: .whitespaces)), v >= 0, v <= maxReps else { return nil }
        return v
    }

    public static func clampWeight(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), maxWeight) : 0 }
    public static func clampReps(_ v: Int) -> Int { min(max(v, 0), maxReps) }

    /// Clamps a set's numbers into range before it is stored.
    public static func sanitize(_ set: SetEntry) -> SetEntry {
        var s = set
        s.weight = clampWeight(s.weight)
        s.reps = clampReps(s.reps)
        return s
    }
}

// MARK: - Formatting helpers

public enum Fmt {
    /// "135", "137.5", "61.25"
    public static func weight(_ value: Double) -> String {
        // Stored values are clamped by Input.sanitize, but never trap on bad data.
        guard value.isFinite, abs(value) < 1e12 else { return "—" }
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        var s = String(format: "%.2f", rounded)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    /// Large volumes: "12,345" / "1.2M".
    public static func volume(_ value: Double) -> String {
        if value >= 10_000_000 { return String(format: "%.1fM", value / 1_000_000) }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: value.rounded())) ?? String(Int(value))
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    public static func timer(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
