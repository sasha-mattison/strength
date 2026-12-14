import Foundation
import GRDB

// MARK: - Enums

public enum Sex: String, Codable, Hashable, Sendable, DatabaseValueConvertible { case male, female }

public enum ActivityLevel: String, Codable, CaseIterable, Hashable, Sendable, DatabaseValueConvertible {
    case sedentary, light, moderate, very, extra

    public var factor: Double {
        switch self {
        case .sedentary: 1.2
        case .light: 1.375
        case .moderate: 1.55
        case .very: 1.725
        case .extra: 1.9
        }
    }
}

public enum GoalPreset: String, Codable, CaseIterable, Hashable, Sendable, DatabaseValueConvertible {
    case cut, maintain, bulk, custom
}

public enum MacroMode: String, Codable, Hashable, Sendable, DatabaseValueConvertible { case preset, custom }

public enum MealSlot: String, Codable, CaseIterable, Hashable, Sendable, DatabaseValueConvertible {
    case breakfast, lunch, dinner, snacks
}

public enum LogOrigin: String, Codable, Hashable, Sendable, DatabaseValueConvertible {
    case search, barcode, label, photo, description, manual
}

public enum FoodSource: String, Codable, Hashable, Sendable, DatabaseValueConvertible {
    case usda, off, custom, label
}

public enum JobStatus: String, Codable, Hashable, Sendable, DatabaseValueConvertible {
    case queued, running, done, failed, cancelled
}

// MARK: - Records

/// The user's profile, goal and macro settings. Single row, `id = 1`.
public struct NutritionProfile: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "nutritionProfile"

    public var id: Int64 = 1
    public var sex: Sex
    public var birthYear: Int
    public var heightCm: Double
    public var activity: ActivityLevel
    public var preset: GoalPreset
    public var customKcal: Int?
    public var cutPercent: Double
    public var bulkPercent: Double
    public var macroMode: MacroMode
    public var proteinPerLb: Double
    public var fatPercent: Double
    public var customProtein: Int?
    public var customCarbs: Int?
    public var customFat: Int?
    public var retargetOnWeighIn: Bool

    public init(
        sex: Sex, birthYear: Int, heightCm: Double, activity: ActivityLevel,
        preset: GoalPreset, customKcal: Int? = nil, cutPercent: Double = -20, bulkPercent: Double = 10,
        macroMode: MacroMode = .preset, proteinPerLb: Double = 1.0, fatPercent: Double = 25,
        customProtein: Int? = nil, customCarbs: Int? = nil, customFat: Int? = nil,
        retargetOnWeighIn: Bool = true
    ) {
        self.sex = sex
        self.birthYear = birthYear
        self.heightCm = heightCm
        self.activity = activity
        self.preset = preset
        self.customKcal = customKcal
        self.cutPercent = cutPercent
        self.bulkPercent = bulkPercent
        self.macroMode = macroMode
        self.proteinPerLb = proteinPerLb
        self.fatPercent = fatPercent
        self.customProtein = customProtein
        self.customCarbs = customCarbs
        self.customFat = customFat
        self.retargetOnWeighIn = retargetOnWeighIn
    }

    public static let `default` = NutritionProfile(
        sex: .male, birthYear: 1995, heightCm: 178, activity: .moderate, preset: .maintain)
}

public struct BodyWeight: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "bodyWeight"

    public var id: Int64?
    /// Local `yyyy-MM-dd`.
    public var day: String
    public var weight: Double
    public var unit: WeightUnit
    public var loggedAt: Date

    public init(id: Int64? = nil, day: String, weight: Double, unit: WeightUnit, loggedAt: Date = Date()) {
        self.id = id
        self.day = day
        self.weight = weight
        self.unit = unit
        self.loggedAt = loggedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// A food with nutrition per 100 g.
public struct Food: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "food"

    public var id: Int64?
    public var name: String
    public var brand: String?
    public var barcode: String?
    public var source: FoodSource
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var fiber: Double?
    public var sugar: Double?
    public var sodiumMg: Double?
    public var servingGrams: Double?
    public var servingLabel: String?

    public init(
        id: Int64? = nil, name: String, brand: String? = nil, barcode: String? = nil, source: FoodSource,
        kcal: Double, protein: Double, carbs: Double, fat: Double,
        fiber: Double? = nil, sugar: Double? = nil, sodiumMg: Double? = nil,
        servingGrams: Double? = nil, servingLabel: String? = nil
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.source = source
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.sodiumMg = sodiumMg
        self.servingGrams = servingGrams
        self.servingLabel = servingLabel
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// A logged food. Nutrition values are the totals for `grams` (a snapshot, independent of `food`).
public struct FoodLogEntry: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "foodLogEntry"

    public var id: Int64?
    public var day: String
    public var meal: MealSlot
    public var foodId: Int64?
    public var name: String
    public var grams: Double
    public var servingLabel: String?
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var fiber: Double?
    public var sugar: Double?
    public var sodiumMg: Double?
    public var origin: LogOrigin
    public var estimated: Bool
    public var loggedAt: Date

    public init(
        id: Int64? = nil, day: String, meal: MealSlot, foodId: Int64? = nil, name: String, grams: Double,
        servingLabel: String? = nil, kcal: Double, protein: Double, carbs: Double, fat: Double,
        fiber: Double? = nil, sugar: Double? = nil, sodiumMg: Double? = nil,
        origin: LogOrigin, estimated: Bool = false, loggedAt: Date = Date()
    ) {
        self.id = id
        self.day = day
        self.meal = meal
        self.foodId = foodId
        self.name = name
        self.grams = grams
        self.servingLabel = servingLabel
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.sodiumMg = sodiumMg
        self.origin = origin
        self.estimated = estimated
        self.loggedAt = loggedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// The macro targets in force on one day (primary key `day`).
public struct DailyGoal: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "dailyGoal"

    public var day: String
    public var kcal: Int
    public var protein: Int
    public var carbs: Int
    public var fat: Int

    public init(day: String, kcal: Int, protein: Int, carbs: Int, fat: Int) {
        self.day = day
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }
}

public struct AnalysisJob: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "analysisJob"

    public var id: Int64?
    public var day: String
    public var meal: MealSlot
    /// Relative to Application Support.
    public var photoPath: String?
    public var text: String?
    public var status: JobStatus
    public var progress: Double
    public var resultJSON: String?
    public var error: String?
    public var createdAt: Date

    public init(
        id: Int64? = nil, day: String, meal: MealSlot, photoPath: String? = nil, text: String? = nil,
        status: JobStatus = .queued, progress: Double = 0, resultJSON: String? = nil, error: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.day = day
        self.meal = meal
        self.photoPath = photoPath
        self.text = text
        self.status = status
        self.progress = progress
        self.resultJSON = resultJSON
        self.error = error
        self.createdAt = createdAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: - Day key

extension Date {
    /// Local `yyyy-MM-dd` for this instant in `cal`'s time zone.
    public func dayKey(_ cal: Calendar = .current) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
