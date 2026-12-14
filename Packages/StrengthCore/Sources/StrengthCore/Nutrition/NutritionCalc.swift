import Foundation

public struct MacroTotals: Hashable, Sendable {
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double

    public init(kcal: Double, protein: Double, carbs: Double, fat: Double) {
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }

    public static let zero = MacroTotals(kcal: 0, protein: 0, carbs: 0, fat: 0)

    public static func + (a: MacroTotals, b: MacroTotals) -> MacroTotals {
        MacroTotals(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat)
    }
}

public enum NutritionCalc {
    static let lbPerKg = 2.20462262185

    /// Mifflin–St Jeor BMR times the activity factor.
    public static func maintenanceKcal(profile: NutritionProfile, weightKg: Double, on date: Date, calendar: Calendar = .current) -> Double {
        let age = Double(calendar.component(.year, from: date) - profile.birthYear)
        let base = 10 * weightKg + 6.25 * profile.heightCm - 5 * age + (profile.sex == .male ? 5 : -161)
        return base * profile.activity.factor
    }

    public static func targets(profile: NutritionProfile, weightKg: Double, on date: Date, calendar: Calendar = .current) -> DailyGoal {
        let maintenance = maintenanceKcal(profile: profile, weightKg: weightKg, on: date, calendar: calendar)
        let rawKcal: Double
        switch profile.preset {
        case .maintain: rawKcal = maintenance
        case .cut: rawKcal = maintenance * (1 + profile.cutPercent / 100)
        case .bulk: rawKcal = maintenance * (1 + profile.bulkPercent / 100)
        case .custom: rawKcal = Double(profile.customKcal ?? Int(maintenance.rounded()))
        }
        // A typed custom value is used exactly; computed values round to 10.
        let kcal = (profile.preset == .custom && profile.customKcal != nil)
            ? profile.customKcal! : Int((rawKcal / 10).rounded() * 10)

        let protein: Int, fat: Int, carbs: Int
        switch profile.macroMode {
        case .custom:
            protein = profile.customProtein ?? 0
            carbs = profile.customCarbs ?? 0
            fat = profile.customFat ?? 0
        case .preset:
            protein = Int((profile.proteinPerLb * weightKg * lbPerKg).rounded())
            fat = Int((Double(kcal) * profile.fatPercent / 100 / 9).rounded())
            carbs = max(0, Int((Double(kcal - 4 * protein - 9 * fat) / 4).rounded()))
        }
        return DailyGoal(day: date.dayKey(calendar), kcal: kcal, protein: protein, carbs: carbs, fat: fat)
    }

    /// `food` is per 100 g.
    public static func amount(of food: Food, grams: Double) -> MacroTotals {
        let f = grams / 100
        return MacroTotals(kcal: food.kcal * f, protein: food.protein * f, carbs: food.carbs * f, fat: food.fat * f)
    }

    public static func totals(_ entries: [FoodLogEntry]) -> MacroTotals {
        entries.reduce(.zero) { $0 + MacroTotals(kcal: $1.kcal, protein: $1.protein, carbs: $1.carbs, fat: $1.fat) }
    }
}
