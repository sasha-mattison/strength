import Foundation
import GRDB
import Testing
@testable import StrengthCore

@Suite struct MealEstimateTests {
    @Test func decodesProseWrappedJSON() throws {
        let out = "Sure! Here you go:\n[{\"name\":\"rice\",\"grams\":200,\"kcal\":260,\"protein\":5,\"carbs\":57,\"fat\":0.6,},]\nEnjoy"
        let items = try MealEstimate.decode(out)
        #expect(items.count == 1)
        #expect(items[0].name == "rice")
        #expect(items[0].grams == 200)
    }

    @Test func emptyArrayIsEmpty() throws {
        #expect(try MealEstimate.decode("[]") == [])
    }

    @Test func garbageThrows() {
        #expect(throws: MealEstimateError.unreadable) { try MealEstimate.decode("I can't see any food") }
    }

    @Test func clampsValues() throws {
        let items = try MealEstimate.decode(#"[{"name":"x","grams":99999,"kcal":-5,"protein":1,"carbs":1,"fat":1}]"#)
        #expect(items[0].grams == 3000)
        #expect(items[0].kcal == 0)
    }

    @Test func truncatedOutputKeepsCompleteItems() throws {
        let out = #"[{"name":"rice","grams":200,"kcal":260,"protein":5,"carbs":57,"fat":0.6},{"name":"chick"#
        let items = try MealEstimate.decode(out)
        #expect(items.map(\.name) == ["rice"])
        #expect(throws: MealEstimateError.unreadable) { try MealEstimate.decode(#"[{"name":"ri"#) }
    }

    @Test func matchUsesDatabaseMacros() throws {
        let db = try AppDatabase.inMemory()
        let item = EstimatedItem(name: "chicken breasts", grams: 200, kcal: 999, protein: 1, carbs: 1, fat: 1)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let e = try FoodMatcher(db: db).resolve([item], day: "2026-12-13", meal: .lunch, origin: .photo, loggedAt: at)
        #expect(e.count == 1)
        #expect(e[0].foodId != nil)
        #expect(e[0].estimated)
        #expect(e[0].loggedAt == at)
        let food = try #require(try db.writer.read { try Food.fetchOne($0, key: e[0].foodId!) })
        #expect(e[0].kcal == NutritionCalc.amount(of: food, grams: 200).kcal)
        #expect(e[0].kcal != 999)
    }

    @Test func unmatchedKeepsModelNumbers() throws {
        let db = try AppDatabase.inMemory()
        let item = EstimatedItem(name: "grandma's mystery casserole", grams: 300, kcal: 450, protein: 20, carbs: 40, fat: 15)
        let e = try FoodMatcher(db: db).resolve([item], day: "2026-12-13", meal: .dinner, origin: .description, loggedAt: .now)
        #expect(e[0].foodId == nil)
        #expect(e[0].estimated)
        #expect(e[0].kcal == 450 && e[0].protein == 20 && e[0].grams == 300)
    }

    @Test func pendingJobsSurviveReopen() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("job-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        do {
            let db = try AppDatabase(try DatabasePool(path: path))
            _ = try db.enqueueJob(AnalysisJob(day: "2026-12-13", meal: .lunch, text: "rice"))
        }
        let db = try AppDatabase(try DatabasePool(path: path))
        #expect(try db.pendingJobs().count == 1)
    }

    @Test func jobLifecycleAndRequeue() throws {
        let db = try AppDatabase.inMemory()
        var a = try db.enqueueJob(AnalysisJob(day: "2026-12-13", meal: .lunch, text: "a"))
        var b = try db.enqueueJob(AnalysisJob(day: "2026-12-13", meal: .dinner, text: "b"))
        let c = try db.enqueueJob(AnalysisJob(day: "2026-12-14", meal: .dinner, text: "c"))
        #expect(a.id != nil)
        #expect(try db.jobs(day: "2026-12-13").map(\.text) == ["a", "b"])
        a.status = .running; a.progress = 0.6
        try db.updateJob(a)
        b.status = .done
        try db.updateJob(b)
        #expect(try db.pendingJobs().count == 2)
        try db.requeueRunningJobs()
        let pending = try db.pendingJobs()
        #expect(pending.map(\.status) == [.queued, .queued])
        #expect(pending.allSatisfy { $0.progress == 0 })
        #expect(try db.jobs(day: "2026-12-13").first { $0.text == "b" }?.status == .done)
        try db.deleteJob(id: c.id!)
        #expect(try db.jobs(day: "2026-12-14").isEmpty)
    }
}
