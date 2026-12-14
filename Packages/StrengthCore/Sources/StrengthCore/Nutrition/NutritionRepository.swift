import Foundation
import GRDB

extension AppDatabase {
    /// Foods matching every word of `query` as a prefix. Custom and label foods come first, then
    /// recently logged ones, then shorter names. An empty query returns recently logged foods.
    public func searchFoods(_ query: String, limit: Int = 50) throws -> [Food] {
        let words = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return try writer.read { db in
            let recent = "LEFT JOIN (SELECT foodId, MAX(loggedAt) AS lastLogged FROM foodLogEntry GROUP BY foodId) r ON r.foodId = food.id"
            if words.isEmpty {
                return try Food.fetchAll(db, sql: """
                    SELECT food.* FROM food \(recent)
                    WHERE r.lastLogged IS NOT NULL
                    ORDER BY r.lastLogged DESC LIMIT ?
                    """, arguments: [limit])
            }
            let match = words.map { "\"\($0)\"*" }.joined(separator: " ")
            return try Food.fetchAll(db, sql: """
                SELECT food.* FROM food
                JOIN foodSearch ON foodSearch.rowid = food.id AND foodSearch MATCH ?
                \(recent)
                ORDER BY food.source IN ('custom', 'label') DESC,
                         r.lastLogged IS NOT NULL DESC,
                         r.lastLogged DESC,
                         length(food.name), food.id
                LIMIT ?
                """, arguments: [match, limit])
        }
    }

    /// Inserts (no id) or updates a food and returns it with its id. A barcode is stored in its
    /// canonical form (`Barcode.normalized`); one that isn't a valid code is dropped.
    @discardableResult
    public func saveFood(_ food: Food) throws -> Food {
        try writer.write { try Self.saveFood(food, $0) }
    }

    private static func saveFood(_ food: Food, _ db: Database) throws -> Food {
        var saved = food
        saved.barcode = food.barcode.flatMap(Barcode.normalized)
        try saved.save(db)
        return saved
    }
}

// MARK: - Profile, weight, goals, log

extension AppDatabase {
    /// The saved profile, or nil. The default profile is never persisted implicitly.
    public func nutritionProfile() throws -> NutritionProfile? {
        try writer.read { try NutritionProfile.fetchOne($0, key: 1) }
    }

    /// Saves the profile and rewrites `now`'s goal when a weight exists.
    public func saveNutritionProfile(_ p: NutritionProfile, now: Date = .now, calendar: Calendar = .current) throws {
        try writer.write { db in
            var profile = p
            profile.id = 1
            try profile.save(db)
            if let kg = try Self.latestWeightKg(db) {
                try NutritionCalc.targets(profile: profile, weightKg: kg, on: now, calendar: calendar).save(db)
            }
        }
    }

    /// One row per day (replaced on re-log). Retargets today's goal when `retargetOnWeighIn`; a backdated
    /// weigh-in never touches past days' goals.
    public func logBodyWeight(_ weight: Double, unit: WeightUnit, at: Date = .now, now: Date = .now, calendar: Calendar = .current) throws {
        try writer.write { db in
            let day = at.dayKey(calendar)
            try db.execute(sql: "DELETE FROM bodyWeight WHERE day = ?", arguments: [day])
            var row = BodyWeight(day: day, weight: weight, unit: unit, loggedAt: at)
            try row.insert(db)
            if let profile = try NutritionProfile.fetchOne(db, key: 1), profile.retargetOnWeighIn,
               day == now.dayKey(calendar) {
                let kg = unit.convert(weight, to: .kg)
                try NutritionCalc.targets(profile: profile, weightKg: kg, on: at, calendar: calendar).save(db)
            }
        }
    }

    /// Weigh-ins on or after `since`'s day, oldest first.
    public func bodyWeights(since: Date? = nil, calendar: Calendar = .current) throws -> [BodyWeight] {
        try writer.read { db in
            if let since {
                return try BodyWeight.fetchAll(db, sql: "SELECT * FROM bodyWeight WHERE day >= ? ORDER BY day, loggedAt",
                                               arguments: [since.dayKey(calendar)])
            }
            return try BodyWeight.fetchAll(db, sql: "SELECT * FROM bodyWeight ORDER BY day, loggedAt")
        }
    }

    public func latestWeightKg() throws -> Double? {
        try writer.read { try Self.latestWeightKg($0) }
    }

    private static func latestWeightKg(_ db: Database) throws -> Double? {
        try BodyWeight.fetchOne(db, sql: "SELECT * FROM bodyWeight ORDER BY day DESC, loggedAt DESC LIMIT 1")
            .map { $0.unit.convert($0.weight, to: .kg) }
    }

    /// The stored snapshot for `day`, otherwise targets from the latest profile and weight (not stored).
    public func goal(for day: String, now: Date = .now, calendar: Calendar = .current) throws -> DailyGoal? {
        try writer.read { db in
            if let stored = try DailyGoal.fetchOne(db, key: day) { return stored }
            return try Self.computedGoal(db, day: day, now: now, calendar: calendar)
        }
    }

    private static func computedGoal(_ db: Database, day: String, now: Date, calendar: Calendar) throws -> DailyGoal? {
        guard let profile = try NutritionProfile.fetchOne(db, key: 1), let kg = try latestWeightKg(db) else { return nil }
        var g = NutritionCalc.targets(profile: profile, weightKg: kg, on: now, calendar: calendar)
        g.day = day
        return g
    }

    /// Inserts the entry and snapshots that day's goal if missing (and a profile and weight exist).
    @discardableResult
    public func addEntry(_ e: FoodLogEntry, calendar: Calendar = .current) throws -> FoodLogEntry {
        try writer.write { try Self.addEntry(e, db: $0, calendar: calendar) }
    }

    /// In one transaction: saves `food` first when it has no id (an Open Food Facts product found by
    /// barcode, so it shows in recents), points the entry at it, then adds the entry.
    @discardableResult
    public func addEntry(_ e: FoodLogEntry, saving food: Food, calendar: Calendar = .current) throws -> FoodLogEntry {
        try writer.write { db in
            let stored = food.id == nil ? try Self.saveFood(food, db) : food
            var entry = e
            entry.foodId = stored.id
            return try Self.addEntry(entry, db: db, calendar: calendar)
        }
    }

    private static func addEntry(_ e: FoodLogEntry, db: Database, calendar: Calendar) throws -> FoodLogEntry {
        var saved = e
        try saved.insert(db)
        if try DailyGoal.fetchOne(db, key: e.day) == nil,
           let g = try computedGoal(db, day: e.day, now: e.loggedAt, calendar: calendar) {
            try g.save(db)
        }
        return saved
    }

    public func updateEntry(_ e: FoodLogEntry) throws {
        try writer.write { try e.update($0) }
    }

    public func deleteEntry(id: Int64) throws {
        try writer.write { _ = try FoodLogEntry.deleteOne($0, key: id) }
    }

    /// Entries for `day` in meal order, then logged time.
    public func entries(day: String) throws -> [FoodLogEntry] {
        let all = try writer.read { try FoodLogEntry.fetchAll($0, sql: "SELECT * FROM foodLogEntry WHERE day = ? ORDER BY loggedAt, id", arguments: [day]) }
        let order = MealSlot.allCases
        return all.enumerated().sorted {
            let (a, b) = (order.firstIndex(of: $0.element.meal)!, order.firstIndex(of: $1.element.meal)!)
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
    }

    /// Totals per day for days in `from...to` that have entries.
    public func dailyTotals(from: String, to: String) throws -> [String: MacroTotals] {
        let all = try writer.read { try FoodLogEntry.fetchAll($0, sql: "SELECT * FROM foodLogEntry WHERE day BETWEEN ? AND ?", arguments: [from, to]) }
        return Dictionary(grouping: all, by: \.day).mapValues(NutritionCalc.totals)
    }

    /// Oldest first, `weeks` weeks ending with the week containing `endingOn`. Averages count only
    /// days with entries; `goalKcal` is the mean of those days' stored goals.
    public func weeklyAverages(weeks: Int, endingOn: Date, calendar: Calendar = .current)
        throws -> [(weekStart: Date, avg: MacroTotals, goalKcal: Int?, daysLogged: Int)] {
        guard weeks > 0, let lastStart = calendar.dateInterval(of: .weekOfYear, for: endingOn)?.start else { return [] }
        return try (0..<weeks).reversed().map { back in
            let start = calendar.date(byAdding: .weekOfYear, value: -back, to: lastStart)!
            let end = calendar.date(byAdding: .day, value: 6, to: start)!
            let (from, to) = (start.dayKey(calendar), end.dayKey(calendar))
            let totals = try dailyTotals(from: from, to: to)
            let goals = try writer.read { db in
                try DailyGoal.fetchAll(db, sql: "SELECT * FROM dailyGoal WHERE day BETWEEN ? AND ?", arguments: [from, to])
            }.filter { totals[$0.day] != nil }
            let n = totals.count
            let avg = n == 0 ? MacroTotals.zero : totals.values.reduce(.zero, +).scaled(1 / Double(n))
            let goalKcal = goals.isEmpty ? nil : Int((Double(goals.map(\.kcal).reduce(0, +)) / Double(goals.count)).rounded())
            return (start, avg, goalKcal, n)
        }
    }
}

extension MacroTotals {
    fileprivate func scaled(_ f: Double) -> MacroTotals {
        MacroTotals(kcal: kcal * f, protein: protein * f, carbs: carbs * f, fat: fat * f)
    }
}
