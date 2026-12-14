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

    @Test func proseBracketBeforeArray() throws {
        let out = "Breakdown [per photo]:\n[{\"name\":\"rice\",\"grams\":200,\"kcal\":260,\"protein\":5,\"carbs\":57,\"fat\":0.6}]"
        #expect(try MealEstimate.decode(out).map(\.name) == ["rice"])
    }

    @Test func malformedItemIsCountedAndTruncationFlagged() throws {
        let out = #"[{"name":"a","grams":10,"kcal":5,"protein":1,"carbs":1,"fat":1},{"name":"b","grams":10},{"name":"c","grams":5,"kcal":9,"protein":1,"carbs":1},{"name":"d"#
        let r = try MealEstimate.decodeDetailed(out)
        #expect(r.items.map(\.name) == ["a", "c"])
        #expect(r.dropped == 1)
        #expect(r.truncated)
        #expect(r.items[0].incomplete == false)
        #expect(r.items[1].incomplete && r.items[1].fat == 0)
        let ok = try MealEstimate.decodeDetailed("[]")
        #expect(!ok.truncated && ok.dropped == 0)
    }

    @Test func capsAndNonFiniteValues() throws {
        let out = #"[{"name":"x","grams":10,"kcal":99999,"protein":5000,"carbs":1e999,"fat":2,"confidence":7},{"name":"y","grams":1e999,"kcal":1,"protein":1,"carbs":1,"fat":1}]"#
        let r = try MealEstimate.decodeDetailed(out)
        #expect(r.items.count == 1 && r.dropped == 1)
        let i = r.items[0]
        #expect(i.kcal == 10000 && i.protein == 1000 && i.carbs == 0 && i.incomplete && i.confidence == 1)
    }

    @Test func trailingCommaCleanupIgnoresStrings() throws {
        let out = #"[{"name":"salt, }","grams":10,"kcal":5,"protein":1,"carbs":1,"fat":1,},]"#
        #expect(try MealEstimate.decode(out).map(\.name) == ["salt, }"])
    }

    @Test func matchAvoidsFalsePositives() throws {
        let db = try AppDatabase.inMemory()
        func resolve(_ n: String) throws -> (FoodLogEntry, String?) {
            let e = try FoodMatcher(db: db).resolve([EstimatedItem(name: n, grams: 100, kcal: 1, protein: 1, carbs: 1, fat: 1)],
                                                    day: "2026-12-13", meal: .lunch, origin: .photo, loggedAt: .now)[0]
            return (e, e.name.lowercased())
        }
        let rice = try resolve("rice")
        #expect(rice.0.foodId != nil && !rice.1!.contains("cake"))
        let apple = try resolve("apple")
        #expect(apple.0.foodId != nil && !apple.1!.contains("pie"))
        #expect(try resolve("chicken breast").0.foodId != nil)
        #expect(try resolve("grandma's mystery casserole").0.foodId == nil)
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

@Suite struct SHA256FileTests {
    private func temp(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sha-\(UUID().uuidString)")
        try data.write(to: url)
        return url
    }

    @Test func sha256OfFile() throws {
        let url = try temp(Data("abc".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func sha256OfEmptyFile() throws {
        let url = try temp(Data())
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try sha256(of: url) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    /// A million "a"s read in odd-sized chunks: crosses block, chunk and padding boundaries.
    @Test func sha256OfMillionAInChunks() throws {
        let url = try temp(Data(repeating: UInt8(ascii: "a"), count: 1_000_000))
        defer { try? FileManager.default.removeItem(at: url) }
        let expected = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
        #expect(try sha256(of: url) == expected)
        #expect(try sha256(of: url, chunkSize: 1000 - 1) == expected)
    }

    @Test func sha256TwoBlockMessage() {
        var h = SHA256Digest()
        h.update(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
        #expect(h.finalizeHex() == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func missingFileThrows() {
        #expect(throws: (any Error).self) { try sha256(of: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)")) }
    }
}
