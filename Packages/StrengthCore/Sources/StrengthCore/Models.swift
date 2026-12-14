import Foundation
import GRDB

public enum WeightUnit: String, Codable, CaseIterable, Hashable, Sendable, DatabaseValueConvertible {
    case lb, kg

    public static let lbPerKg = 2.20462262185

    /// Converts `value` expressed in `self` into `target`.
    public func convert(_ value: Double, to target: WeightUnit) -> Double {
        switch (self, target) {
        case (.lb, .kg): value / Self.lbPerKg
        case (.kg, .lb): value * Self.lbPerKg
        default: value
        }
    }
}

public enum SetType: String, Codable, CaseIterable, Hashable, Sendable, DatabaseValueConvertible {
    case warmup, working, failure, drop, cooldown

    /// Working, failure and drop sets count toward volume, PRs and muscle load.
    public var isHard: Bool { self == .working || self == .failure || self == .drop }

    public var label: String {
        switch self {
        case .warmup: "Warm-up"
        case .working: "Working"
        case .failure: "Failure"
        case .drop: "Drop set"
        case .cooldown: "Cool-down"
        }
    }

    /// Badge letter; working sets show their number instead.
    public var badge: String? {
        switch self {
        case .warmup: "W"
        case .working: nil
        case .failure: "F"
        case .drop: "D"
        case .cooldown: "C"
        }
    }
}

/// An exercise from the bundled library or created by the user. Carries its own
/// progression, rest and volume settings (per-exercise rules).
public struct Exercise: Codable, Identifiable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "exercise"

    public var id: String
    public var name: String
    public var equipment: String?
    public var mechanic: String?
    public var category: String?
    public var force: String?
    public var primaryMuscles: [String]
    public var secondaryMuscles: [String]
    public var instructions: [String]
    public var isCustom: Bool
    /// Double progression: when every working set reaches this many reps, add `increment`.
    public var repTarget: Int
    public var increment: Double
    public var incrementUnit: WeightUnit
    public var restSeconds: Int
    /// Count weight twice for volume (e.g. dumbbells logged per dumbbell).
    public var countDouble: Bool
    /// Weight means load added to bodyweight (pull-ups, dips).
    public var isBodyweight: Bool

    public init(
        id: String, name: String, equipment: String? = nil, mechanic: String? = nil,
        category: String? = nil, force: String? = nil, primaryMuscles: [String] = [],
        secondaryMuscles: [String] = [], instructions: [String] = [], isCustom: Bool = false,
        repTarget: Int = 8, increment: Double = 5, incrementUnit: WeightUnit = .lb,
        restSeconds: Int = 120, countDouble: Bool = false, isBodyweight: Bool = false
    ) {
        self.id = id; self.name = name; self.equipment = equipment; self.mechanic = mechanic
        self.category = category; self.force = force; self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles; self.instructions = instructions
        self.isCustom = isCustom; self.repTarget = repTarget; self.increment = increment
        self.incrementUnit = incrementUnit; self.restSeconds = restSeconds
        self.countDouble = countDouble; self.isBodyweight = isBodyweight
    }
}

/// A workout day template (Push, Pull, Legs, or custom).
public struct Day: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "day"
    public var id: Int64?
    public var name: String
    public var sortOrder: Int

    public init(id: Int64? = nil, name: String, sortOrder: Int) {
        self.id = id; self.name = name; self.sortOrder = sortOrder
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public struct TemplateItem: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "templateItem"
    public var id: Int64?
    public var dayId: Int64
    public var exerciseId: String
    public var sortOrder: Int
    public var sets: Int
    /// Items sharing a group number are a superset (2) or circuit (3+).
    public var supersetGroup: Int?

    public init(id: Int64? = nil, dayId: Int64, exerciseId: String, sortOrder: Int, sets: Int, supersetGroup: Int? = nil) {
        self.id = id; self.dayId = dayId; self.exerciseId = exerciseId
        self.sortOrder = sortOrder; self.sets = sets; self.supersetGroup = supersetGroup
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// A performed (or in-progress) workout. `endedAt == nil` means in progress.
public struct WorkoutSession: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "workoutSession"
    public var id: Int64?
    public var dayId: Int64?
    public var dayName: String
    public var startedAt: Date
    public var endedAt: Date?
    /// Session RPE (1–10), rated at the end of the workout.
    public var rpe: Int?

    public init(id: Int64? = nil, dayId: Int64?, dayName: String, startedAt: Date, endedAt: Date? = nil, rpe: Int? = nil) {
        self.id = id; self.dayId = dayId; self.dayName = dayName
        self.startedAt = startedAt; self.endedAt = endedAt; self.rpe = rpe
    }

    public var duration: TimeInterval? { endedAt.map { $0.timeIntervalSince(startedAt) } }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// An exercise slot within a session (copied from the template; can be swapped/added/skipped).
public struct SessionItem: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "sessionItem"
    public var id: Int64?
    public var sessionId: Int64
    public var exerciseId: String
    public var sortOrder: Int
    public var plannedSets: Int
    public var skipped: Bool
    public var supersetGroup: Int?

    public init(id: Int64? = nil, sessionId: Int64, exerciseId: String, sortOrder: Int, plannedSets: Int, skipped: Bool = false, supersetGroup: Int? = nil) {
        self.id = id; self.sessionId = sessionId; self.exerciseId = exerciseId
        self.sortOrder = sortOrder; self.plannedSets = plannedSets; self.skipped = skipped
        self.supersetGroup = supersetGroup
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// One set in a session. Planned sets exist (uncompleted) from the start of the workout so the
/// whole table is visible and survives the app being killed. Weight is stored in the unit it was entered in.
public struct SetEntry: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "setEntry"
    public var id: Int64?
    public var sessionId: Int64
    public var sessionItemId: Int64
    public var exerciseId: String
    public var setIndex: Int
    public var weight: Double
    public var unit: WeightUnit
    public var reps: Int
    public var setType: SetType
    public var completed: Bool
    public var note: String?
    public var loggedAt: Date

    public init(
        id: Int64? = nil, sessionId: Int64, sessionItemId: Int64, exerciseId: String, setIndex: Int,
        weight: Double, unit: WeightUnit, reps: Int, setType: SetType = .working, completed: Bool = true,
        note: String? = nil, loggedAt: Date = .now
    ) {
        self.id = id; self.sessionId = sessionId; self.sessionItemId = sessionItemId
        self.exerciseId = exerciseId; self.setIndex = setIndex; self.weight = weight
        self.unit = unit; self.reps = reps; self.setType = setType; self.completed = completed
        self.note = note; self.loggedAt = loggedAt
    }

    public var isWarmup: Bool { setType == .warmup }
    /// Completed working/failure/drop set: counts for volume, PRs and muscle load.
    public var isHard: Bool { completed && setType.isHard && reps > 0 }

    public func weight(in target: WeightUnit) -> Double { unit.convert(weight, to: target) }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
