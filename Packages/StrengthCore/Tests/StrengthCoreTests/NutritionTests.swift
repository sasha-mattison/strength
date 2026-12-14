import Foundation
import GRDB
import Testing
@testable import StrengthCore

@Suite struct NutritionTests {
    @Test func migrationV3CreatesTables() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "seedExercises")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO workoutSession (id, dayName, startedAt, endedAt) VALUES (1, 'Push', '2026-12-01 10:00:00', '2026-12-01 11:00:00')")
            try db.execute(sql: "INSERT INTO sessionItem (id, sessionId, exerciseId, sortOrder, plannedSets) VALUES (1, 1, 'Pullups', 0, 3)")
            try db.execute(sql: """
                INSERT INTO setEntry (sessionId, sessionItemId, exerciseId, setIndex, weight, unit, reps, isWarmup, isAMRAP, loggedAt)
                VALUES (1, 1, 'Pullups', 0, 0, 'lb', 8, 0, 0, '2026-12-01 10:30:00')
                """)
        }
        let db = try AppDatabase(queue)
        try db.writer.read { db in
            for table in ["nutritionProfile", "bodyWeight", "food", "foodLogEntry", "dailyGoal", "analysisJob"] {
                let exists = try db.tableExists(table)
                #expect(exists, "missing \(table)")
            }
        }
        #expect(try db.sessionRows(sessionId: 1)[0].sets.count == 1)
    }

    @Test func recordsRoundTrip() throws {
        let db = try AppDatabase.inMemory()
        try db.writer.write { db in
            var food = Food(name: "Oats", source: .custom, kcal: 380, protein: 13, carbs: 67, fat: 7)
            try food.insert(db)
            var entry = FoodLogEntry(day: "2026-12-14", meal: .breakfast, foodId: food.id, name: "Oats", grams: 50,
                                     kcal: 190, protein: 6.5, carbs: 33.5, fat: 3.5, origin: .search)
            try entry.insert(db)
            try NutritionProfile.default.save(db)
            try DailyGoal(day: "2026-12-14", kcal: 2500, protein: 180, carbs: 250, fat: 70).save(db)
            #expect(try FoodLogEntry.fetchOne(db, key: entry.id!)?.meal == .breakfast)
            #expect(try NutritionProfile.fetchOne(db, key: 1) == NutritionProfile.default)
            try food.delete(db)
            #expect(try FoodLogEntry.fetchOne(db, key: entry.id!)?.foodId == nil)
        }
    }

    @Test func dayKeyIsLocal() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 0, minute: 30))!
        #expect(date.dayKey(cal) == "2026-12-14")
    }

    private var testDate: Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 12))!
    }

    private func profile(_ preset: GoalPreset) -> NutritionProfile {
        NutritionProfile(sex: .male, birthYear: 1996, heightCm: 180, activity: .moderate, preset: preset)
    }

    @Test func targetsFromProfile() {
        let d = testDate
        #expect(abs(NutritionCalc.maintenanceKcal(profile: profile(.maintain), weightKg: 80, on: d) - 2759.0) < 0.1)
        let m = NutritionCalc.targets(profile: profile(.maintain), weightKg: 80, on: d)
        #expect(m.kcal == 2760 && m.protein == 176 && m.fat == 77 && m.carbs == 341)
        #expect(NutritionCalc.targets(profile: profile(.cut), weightKg: 80, on: d).kcal == 2210)
        #expect(NutritionCalc.targets(profile: profile(.bulk), weightKg: 80, on: d).kcal == 3030)
    }

    @Test func customTargetsUnchanged() {
        var p = profile(.custom)
        p.customKcal = 2500
        p.macroMode = .custom
        p.customProtein = 200; p.customCarbs = 250; p.customFat = 70
        let g = NutritionCalc.targets(profile: p, weightKg: 80, on: testDate)
        #expect(g.kcal == 2500 && g.protein == 200 && g.carbs == 250 && g.fat == 70)
    }

    @Test func carbsNeverNegative() {
        var p = profile(.maintain)
        p.proteinPerLb = 3.0
        #expect(NutritionCalc.targets(profile: p, weightKg: 80, on: testDate).carbs == 0)
    }

    @Test func amountScales() {
        let food = Food(name: "X", source: .custom, kcal: 200, protein: 10, carbs: 20, fat: 4)
        let a = NutritionCalc.amount(of: food, grams: 50)
        #expect(a.kcal == 100 && a.protein == 5 && a.carbs == 10 && a.fat == 2)
    }

    @Test func totalsSum() {
        let e = { (k: Double) in FoodLogEntry(day: "2026-12-13", meal: .lunch, name: "a", grams: 1, kcal: k, protein: 1, carbs: 2, fat: 3, origin: .manual) }
        let t = NutritionCalc.totals([e(100), e(50)])
        #expect(t == MacroTotals(kcal: 150, protein: 2, carbs: 4, fat: 6))
        #expect(NutritionCalc.totals([]) == .zero)
    }

    @Test func seedsUSDAFoods() throws {
        let db = try AppDatabase.inMemory()
        let n = try db.writer.read { try Food.filter(Column("source") == FoodSource.usda).fetchCount($0) }
        #expect(n > 5000)
    }

    @Test func searchFindsChickenBreast() throws {
        let db = try AppDatabase.inMemory()
        let hits = try db.searchFoods("chicken breast")
        #expect(!hits.isEmpty)
        let first = hits[0].name.lowercased()
        #expect(first.contains("chicken") && first.contains("breast"))
        #expect(try db.searchFoods("chick bre").isEmpty == false)
    }

    @Test func customFoodsRankFirst() throws {
        let db = try AppDatabase.inMemory()
        let saved = try db.saveFood(Food(name: "Chicken breast (my deli)", source: .custom,
                                         kcal: 110, protein: 20, carbs: 1, fat: 2))
        #expect(saved.id != nil)
        #expect(try db.searchFoods("chicken breast").first?.id == saved.id)
    }

    @Test func emptyQueryReturnsRecentFoods() throws {
        let db = try AppDatabase.inMemory()
        #expect(try db.searchFoods("").isEmpty)
        let hits = try db.searchFoods("oats")
        let pick = hits[hits.count - 1]
        try db.writer.write { d in
            var e = FoodLogEntry(day: "2026-12-14", meal: .breakfast, foodId: pick.id, name: pick.name, grams: 50,
                                 kcal: 1, protein: 1, carbs: 1, fat: 1, origin: .search)
            try e.insert(d)
        }
        #expect(try db.searchFoods("").map(\.id) == [pick.id])
        #expect(try db.searchFoods("oats").first?.id == pick.id)
        #expect(try db.searchFoods("   ").count == 1)
    }

    @Test func punctuationInQueryDoesNotThrow() throws {
        let db = try AppDatabase.inMemory()
        _ = try db.searchFoods("chicken, \"breast\" (raw) AND* -x:")
    }
}
