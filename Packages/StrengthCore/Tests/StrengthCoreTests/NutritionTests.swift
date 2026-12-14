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
}
