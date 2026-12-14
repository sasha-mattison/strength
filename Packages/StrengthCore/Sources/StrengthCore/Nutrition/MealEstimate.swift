import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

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

// MARK: - File checksum

/// Lowercase hex SHA-256 of a file, read through a `FileHandle` in `chunkSize` pieces so memory
/// stays flat on multi-GB model files. Uses CryptoKit where it exists (fast on device) and the
/// pure-Swift `SHA256Digest` elsewhere (Linux tests).
public func sha256(of url: URL, chunkSize: Int = 1 << 20) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    #if canImport(CryptoKit)
    var hasher = CryptoKit.SHA256()
    #else
    var hasher = SHA256Digest()
    #endif
    while true {
        let done: Bool = try autoreleasepool {
            guard let chunk = try handle.read(upToCount: max(chunkSize, 1)), !chunk.isEmpty else { return true }
            hasher.update(data: chunk)
            return false
        }
        if done { break }
    }
    #if canImport(CryptoKit)
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    #else
    return hasher.finalizeHex()
    #endif
}

#if !canImport(ObjectiveC)
/// Linux has no autorelease pools; just run the body.
@inline(__always) private func autoreleasepool<T>(invoking body: () throws -> T) rethrows -> T { try body() }
#endif

/// Streaming SHA-256 (FIPS 180-4) in pure Swift, so checksums work in core on Linux.
public struct SHA256Digest {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    private var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private var buffer: [UInt8] = []
    /// Total message length in bytes; 64-bit so files over 512 MB (2^32 bits) hash correctly.
    private var length: UInt64 = 0

    public init() { buffer.reserveCapacity(64) }

    public mutating func update(_ data: Data) { update(data: data) }

    public mutating func update(data: Data) {
        length &+= UInt64(data.count)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            if !buffer.isEmpty {
                let take = min(64 - buffer.count, bytes.count)
                buffer.append(contentsOf: bytes[0..<take])
                i = take
                if buffer.count == 64 {
                    buffer.withUnsafeBufferPointer { compress($0.baseAddress!) }
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            while bytes.count - i >= 64 {
                compress(bytes.baseAddress! + i)
                i += 64
            }
            if i < bytes.count { buffer.append(contentsOf: bytes[i...]) }
        }
    }

    public mutating func finalizeHex() -> String {
        let bits = length &* 8
        var tail = buffer
        tail.append(0x80)
        while tail.count % 64 != 56 { tail.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) { tail.append(UInt8(truncatingIfNeeded: bits >> UInt64(shift))) }
        tail.withUnsafeBufferPointer { p in
            for offset in stride(from: 0, to: p.count, by: 64) { compress(p.baseAddress! + offset) }
        }
        buffer.removeAll()
        return h.map { word in
            let s = String(word, radix: 16)
            return String(repeating: "0", count: 8 - s.count) + s
        }.joined()
    }

    private mutating func compress(_ block: UnsafePointer<UInt8>) {
        var w = [UInt32](repeating: 0, count: 64)
        for t in 0..<16 {
            w[t] = UInt32(block[t * 4]) << 24 | UInt32(block[t * 4 + 1]) << 16 | UInt32(block[t * 4 + 2]) << 8 | UInt32(block[t * 4 + 3])
        }
        for t in 16..<64 {
            let s0 = w[t - 15].rotr(7) ^ w[t - 15].rotr(18) ^ (w[t - 15] >> 3)
            let s1 = w[t - 2].rotr(17) ^ w[t - 2].rotr(19) ^ (w[t - 2] >> 10)
            w[t] = w[t - 16] &+ s0 &+ w[t - 7] &+ s1
        }
        var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
        for t in 0..<64 {
            let t1 = hh &+ (e.rotr(6) ^ e.rotr(11) ^ e.rotr(25)) &+ ((e & f) ^ (~e & g)) &+ Self.k[t] &+ w[t]
            let t2 = (a.rotr(2) ^ a.rotr(13) ^ a.rotr(22)) &+ ((a & b) ^ (a & c) ^ (b & c))
            hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
        }
        h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d; h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
    }
}

private extension UInt32 {
    @inline(__always) func rotr(_ n: UInt32) -> UInt32 { (self >> n) | (self << (32 - n)) }
}
