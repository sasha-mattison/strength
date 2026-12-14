import Foundation

public struct EstimatedItem: Codable, Hashable, Sendable {
    public var name: String
    public var grams: Double
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var confidence: Double?

    public init(name: String, grams: Double, kcal: Double, protein: Double, carbs: Double, fat: Double, confidence: Double? = nil) {
        self.name = name
        self.grams = grams
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.confidence = confidence
    }
}

public enum MealEstimateError: Error, Equatable { case unreadable }

public enum MealEstimate {
    /// Parses the model's JSON array out of surrounding prose. Tolerates trailing commas and output cut
    /// off mid-array (keeps the complete objects before the cut). Throws `.unreadable` when nothing parses.
    public static func decode(_ modelOutput: String) throws -> [EstimatedItem] {
        guard let start = modelOutput.firstIndex(of: "[") else { throw MealEstimateError.unreadable }
        var objects: [String] = []
        var closed = false
        var depth = 0, inString = false, escaped = false
        var objStart: String.Index?
        var i = modelOutput.index(after: start)
        scan: while i < modelOutput.endIndex {
            let c = modelOutput[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else {
                switch c {
                case "\"": inString = true
                case "{":
                    if depth == 0 { objStart = i }
                    depth += 1
                case "}":
                    if depth > 0 {
                        depth -= 1
                        if depth == 0, let s = objStart { objects.append(String(modelOutput[s...i])); objStart = nil }
                    }
                case "]": if depth == 0 { closed = true; break scan }
                default: break
                }
            }
            i = modelOutput.index(after: i)
        }
        let decoder = JSONDecoder()
        let items: [EstimatedItem] = objects.compactMap { raw in
            let cleaned = raw.replacingOccurrences(of: #",(\s*[}\]])"#, with: "$1", options: .regularExpression)
            guard let data = cleaned.data(using: .utf8), var item = try? decoder.decode(EstimatedItem.self, from: data) else { return nil }
            item.grams = min(max(item.grams, 1), 3000)
            item.kcal = max(item.kcal, 0)
            item.protein = max(item.protein, 0)
            item.carbs = max(item.carbs, 0)
            item.fat = max(item.fat, 0)
            return item
        }
        if items.isEmpty && !(closed && objects.isEmpty) { throw MealEstimateError.unreadable }
        return items
    }
}

/// Turns estimated items into log entries, preferring database foods over the model's own numbers.
public struct FoodMatcher {
    let db: AppDatabase

    public init(db: AppDatabase) { self.db = db }

    /// Entries are not inserted; the caller decides.
    public func resolve(_ items: [EstimatedItem], day: String, meal: MealSlot, origin: LogOrigin, loggedAt: Date) throws -> [FoodLogEntry] {
        try items.map { item in
            let words = Self.words(item.name)
            let query = words.sorted().joined(separator: " ")
            if let food = try db.searchFoods(query, limit: 1).first,
               Self.jaccard(words, Self.words(food.name)) >= 0.5 {
                let m = NutritionCalc.amount(of: food, grams: item.grams)
                return FoodLogEntry(day: day, meal: meal, foodId: food.id, name: food.name, grams: item.grams,
                                    kcal: m.kcal, protein: m.protein, carbs: m.carbs, fat: m.fat,
                                    origin: origin, estimated: true, loggedAt: loggedAt)
            }
            return FoodLogEntry(day: day, meal: meal, name: item.name, grams: item.grams,
                                kcal: item.kcal, protein: item.protein, carbs: item.carbs, fat: item.fat,
                                origin: origin, estimated: true, loggedAt: loggedAt)
        }
    }

    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { w in
            w.count > 1 && w.hasSuffix("s") ? String(w.dropLast()) : String(w)
        })
    }

    static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        let u = a.union(b).count
        return u == 0 ? 0 : Double(a.intersection(b).count) / Double(u)
    }
}

// MARK: - Analysis jobs

extension AppDatabase {
    @discardableResult
    public func enqueueJob(_ job: AnalysisJob) throws -> AnalysisJob {
        try writer.write { db in
            var j = job
            try j.insert(db)
            return j
        }
    }

    public func updateJob(_ job: AnalysisJob) throws {
        try writer.write { try job.update($0) }
    }

    public func jobs(day: String) throws -> [AnalysisJob] {
        try writer.read { try AnalysisJob.fetchAll($0, sql: "SELECT * FROM analysisJob WHERE day = ? ORDER BY createdAt, id", arguments: [day]) }
    }

    /// Queued or running, oldest first.
    public func pendingJobs() throws -> [AnalysisJob] {
        try writer.read { try AnalysisJob.fetchAll($0, sql: "SELECT * FROM analysisJob WHERE status IN ('queued', 'running') ORDER BY createdAt, id") }
    }

    public func deleteJob(id: Int64) throws {
        try writer.write { _ = try AnalysisJob.deleteOne($0, key: id) }
    }

    /// Analysis only runs in the foreground: a job left `running` (app backgrounded or killed) goes back to `queued`.
    public func requeueRunningJobs() throws {
        try writer.write { try $0.execute(sql: "UPDATE analysisJob SET status = 'queued', progress = 0 WHERE status = 'running'") }
    }
}
