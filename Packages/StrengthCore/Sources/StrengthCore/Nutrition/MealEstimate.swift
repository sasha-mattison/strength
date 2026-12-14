import Foundation

public struct EstimatedItem: Codable, Hashable, Sendable {
    public var name: String
    public var grams: Double
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var confidence: Double?
    /// A macro was missing or non-finite in the model output and was set to 0.
    public var incomplete: Bool

    public init(name: String, grams: Double, kcal: Double, protein: Double, carbs: Double, fat: Double,
                confidence: Double? = nil, incomplete: Bool = false) {
        self.name = name
        self.grams = grams
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.confidence = confidence
        self.incomplete = incomplete
    }
}

public enum MealEstimateError: Error, Equatable { case unreadable }

public enum MealEstimate {
    public struct Result: Equatable, Sendable {
        public var items: [EstimatedItem]
        /// Objects discarded for missing name, grams or kcal (or non-finite grams or kcal).
        public var dropped: Int
        /// The output ended before the array closed (the model hit its token cap).
        public var truncated: Bool
    }

    public static func decode(_ modelOutput: String) throws -> [EstimatedItem] {
        try decodeDetailed(modelOutput).items
    }

    /// Parses the model's JSON array out of surrounding prose. Tolerates trailing commas and output cut
    /// off mid-array (keeps the complete objects before the cut). Throws `.unreadable` when nothing parses.
    public static func decodeDetailed(_ modelOutput: String) throws -> Result {
        let chars = Array(modelOutput)
        // First `[` whose next non-space character is `{` or `]`.
        var startIdx: Int?
        for (i, c) in chars.enumerated() where c == "[" {
            var j = i + 1
            while j < chars.count, chars[j].isWhitespace { j += 1 }
            if j < chars.count, chars[j] == "{" || chars[j] == "]" { startIdx = i; break }
        }
        guard let start = startIdx else { throw MealEstimateError.unreadable }
        var objects: [String] = []
        var closed = false
        var depth = 0, inString = false, escaped = false
        var objStart = 0
        var i = start + 1
        while i < chars.count {
            let c = chars[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                if depth == 0 { objStart = i }
                depth += 1
            } else if c == "}" {
                if depth > 0 {
                    depth -= 1
                    if depth == 0 { objects.append(String(chars[objStart...i])) }
                }
            } else if c == "]", depth == 0 {
                closed = true
                break
            }
            i += 1
        }
        var items: [EstimatedItem] = []
        var dropped = 0
        for raw in objects {
            if let item = parse(raw) { items.append(item) } else { dropped += 1 }
        }
        if items.isEmpty && !(closed && objects.isEmpty) { throw MealEstimateError.unreadable }
        return Result(items: items, dropped: dropped, truncated: !closed)
    }

    private static func parse(_ raw: String) -> EstimatedItem? {
        // Out-of-range literals such as 1e999 make the whole object unparseable; turn them into non-numbers.
        let cleaned = stripTrailingCommas(raw)
            .replacingOccurrences(of: #"-?\d+(\.\d+)?[eE][+-]?\d{3,}"#, with: "\"inf\"", options: .regularExpression)
        guard let data = cleaned.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = dict["name"] as? String,
              let grams = number(dict["grams"]), grams.isFinite,
              let kcal = number(dict["kcal"]), kcal.isFinite else { return nil }
        var incomplete = false
        func macro(_ key: String) -> Double {
            guard let v = number(dict[key]), v.isFinite else { incomplete = true; return 0 }
            return min(max(v, 0), 1000)
        }
        let protein = macro("protein"), carbs = macro("carbs"), fat = macro("fat")
        var confidence = number(dict["confidence"])
        if let c = confidence { confidence = c.isFinite ? min(max(c, 0), 1) : nil }
        return EstimatedItem(name: name, grams: min(max(grams, 1), 3000), kcal: min(max(kcal, 0), 10000),
                             protein: protein, carbs: carbs, fat: fat, confidence: confidence, incomplete: incomplete)
    }

    private static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        return nil
    }

    /// Removes commas that directly precede `}` or `]`, ignoring text inside strings.
    static func stripTrailingCommas(_ s: String) -> String {
        let chars = Array(s)
        var out: [Character] = []
        var inString = false, escaped = false
        for (i, c) in chars.enumerated() {
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                out.append(c)
            } else if c == "\"" {
                inString = true
                out.append(c)
            } else if c == "," {
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j] == "}" || chars[j] == "]" { continue }
                out.append(c)
            } else {
                out.append(c)
            }
        }
        return String(out)
    }
}

/// Turns estimated items into log entries, preferring database foods over the model's own numbers.
public struct FoodMatcher {
    let db: AppDatabase

    public init(db: AppDatabase) { self.db = db }

    /// Entries are not inserted; the caller decides.
    public func resolve(_ items: [EstimatedItem], day: String, meal: MealSlot, origin: LogOrigin, loggedAt: Date) throws -> [FoodLogEntry] {
        try items.map { item in
            if let food = try bestMatch(for: item.name) {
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

    /// Among the top 10 search hits, those containing every item word, scored by Jaccard once USDA
    /// qualifier words are ignored; accepted at >= 0.5.
    private func bestMatch(for name: String) throws -> Food? {
        let words = Self.words(name)
        guard !words.isEmpty else { return nil }
        let core = words.subtracting(Self.qualifiers)
        guard !core.isEmpty else { return nil }
        var best: (Food, Double)?
        for food in try db.searchFoods(words.sorted().joined(separator: " "), limit: 10) {
            let fw = Self.words(food.name)
            guard words.isSubset(of: fw) else { continue }
            let score = Self.jaccard(core, fw.subtracting(Self.qualifiers))
            if score >= 0.5, score > (best?.1 ?? 0) { best = (food, score) }
        }
        return best?.0
    }

    static let qualifiers: Set<String> = [
        "raw", "cooked", "boiled", "baked", "roasted", "steamed", "grilled", "plain", "prepared", "fresh",
        "white", "meat", "only", "skin", "without", "with", "boneless", "skinless", "regular", "whole",
        "enriched", "unenriched", "ns", "as", "to", "form", "and", "or", "long", "grain", "broiler", "fryer",
    ]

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
