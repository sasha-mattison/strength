import Foundation

/// Values read off a nutrition label. Numbers are per serving, or per 100 g when `per100g`.
public struct LabelNutrition: Hashable, Sendable {
    public var servingGrams: Double?
    public var servingLabel: String?
    public var per100g: Bool
    public var kcal: Double?
    public var protein: Double?
    public var carbs: Double?
    public var fat: Double?
    public var fiber: Double?
    public var sugar: Double?
    public var sodiumMg: Double?

    public init(
        servingGrams: Double? = nil, servingLabel: String? = nil, per100g: Bool = false,
        kcal: Double? = nil, protein: Double? = nil, carbs: Double? = nil, fat: Double? = nil,
        fiber: Double? = nil, sugar: Double? = nil, sodiumMg: Double? = nil
    ) {
        self.servingGrams = servingGrams
        self.servingLabel = servingLabel
        self.per100g = per100g
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.sodiumMg = sodiumMg
    }
}

extension LabelNutrition {
    /// The serving size when it is usable (finite, 1 ≤ g ≤ 5000), else nil.
    public var validServingGrams: Double? {
        guard let g = servingGrams, g.isFinite, g >= 1, g <= 5000 else { return nil }
        return g
    }

    /// A `.label` food with values normalised to per 100 g. Values read per serving are scaled by
    /// 100 / serving grams; with no usable serving size they are taken as per 100 g. A missing
    /// kcal becomes 0, so callers must require kcal before saving.
    public func toFood(name: String) -> Food {
        let factor = per100g ? 1 : 100 / (validServingGrams ?? 100)
        func scale(_ v: Double?) -> Double? {
            guard let v, v.isFinite else { return nil }
            let s = v * factor
            return s.isFinite ? s : nil
        }
        return Food(
            name: name, source: .label,
            kcal: scale(kcal) ?? 0, protein: scale(protein) ?? 0, carbs: scale(carbs) ?? 0, fat: scale(fat) ?? 0,
            fiber: scale(fiber), sugar: scale(sugar), sodiumMg: scale(sodiumMg),
            servingGrams: validServingGrams, servingLabel: validServingGrams == nil ? nil : servingLabel)
    }
}

/// One piece of recognised text and its box, in a top-left-origin space (any scale).
public struct OCRPiece: Hashable, Sendable {
    public var text: String
    public var minX: Double
    public var minY: Double
    public var maxY: Double

    public init(text: String, minX: Double, minY: Double, maxY: Double) {
        self.text = text
        self.minX = minX
        self.minY = minY
        self.maxY = maxY
    }
}

/// Reads nutrition values from OCR'd label lines (top to bottom).
public enum LabelParser {
    /// Rebuilds label rows from OCR pieces: multi-line pieces are split, pieces that overlap
    /// vertically by at least half the smaller height join one row (left to right), and rows run
    /// top to bottom.
    public static func rows(_ pieces: [OCRPiece]) -> [String] {
        var split: [OCRPiece] = []
        for p in pieces where p.minY.isFinite && p.maxY.isFinite && p.minX.isFinite {
            let parts = p.text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !parts.isEmpty else { continue }
            let h = max(p.maxY - p.minY, 0) / Double(parts.count)
            for (k, t) in parts.enumerated() {
                let top = p.minY + h * Double(k)
                split.append(OCRPiece(text: t, minX: p.minX, minY: top, maxY: top + h))
            }
        }
        split.sort { $0.minY < $1.minY }
        var rows: [(seed: OCRPiece, items: [OCRPiece])] = []
        for p in split {
            let ph = p.maxY - p.minY
            if let i = rows.firstIndex(where: { row in
                let overlap = min(row.seed.maxY, p.maxY) - max(row.seed.minY, p.minY)
                let smaller = min(row.seed.maxY - row.seed.minY, ph)
                return smaller > 0 ? overlap >= smaller / 2 : overlap >= 0
            }) {
                rows[i].items.append(p)
            } else {
                rows.append((p, [p]))
            }
        }
        return rows
            .sorted { ($0.seed.minY + $0.seed.maxY) < ($1.seed.minY + $1.seed.maxY) }
            .map { $0.items.sorted { $0.minX < $1.minX }.map(\.text).joined(separator: " ") }
    }

    static let kJPerKcal = 4.184

    private struct Token {
        var value: Double
        var unit: String
    }

    public static func parse(_ lines: [String]) -> LabelNutrition {
        var out = LabelNutrition()
        /// Which numeric column holds the per-100 g values.
        var column = 0
        /// Index of an energy line that only gave kJ, so a following "250 kcal" line can replace it.
        var kJOnlyLine: Int?

        for (i, raw) in lines.enumerated() {
            let line = normalise(raw)
            guard !line.isEmpty else { continue }

            // Column header: "per 100g  per serving (30g)".
            if !out.per100g, after(line, any: ["calorie", "energy"]) == nil,
               let r = line.range(of: "per 100") ?? line.range(of: "/100") {
                out.per100g = true
                if let s = line.range(of: "serving") {
                    column = s.lowerBound < r.lowerBound ? 1 : 0
                    let grams = tokens(in: Substring(line)).filter { $0.unit == "g" }
                    if out.servingGrams == nil, grams.count >= 2 { out.servingGrams = serving(grams[1 - column].value) }
                    else if out.servingGrams == nil, grams.count == 1, grams[0].value != 100 { out.servingGrams = serving(grams[0].value) }
                }
                continue
            }

            if let r = line.range(of: "serving size") {
                guard out.servingGrams == nil else { continue }
                var rest = line[r.upperBound...]
                // "Serving size" alone, with "2/3 cup (55g)" on the next line.
                if !rest.contains(where: \.isNumber), i + 1 < lines.count { rest = Substring(normalise(lines[i + 1])) }
                if let g = tokens(in: rest).last(where: { $0.unit == "g" }) { out.servingGrams = serving(g.value) }
                if let paren = rest.firstIndex(of: "(") {
                    let label = rest[..<paren].trimmingCharacters(in: CharacterSet(charactersIn: " :.-\t"))
                    if !label.isEmpty { out.servingLabel = label }
                }
                continue
            }

            // A lone "250 kcal" line right after "Energy 1046 kJ".
            if let k = kJOnlyLine, k == i - 1, !line.contains("energy"), !line.contains("calorie") {
                let kcals = tokens(in: Substring(line)).filter { $0.unit == "kcal" }
                if !kcals.isEmpty { out.kcal = pick(kcals, column) }
            }

            if out.kcal == nil, let after = after(line, any: ["calories", "calorie", "energy"]),
               !line.contains("from fat"), !line.contains("a day"), !line.contains("daily value"), !line.contains("diet") {
                let all = tokens(in: after).filter { $0.unit != "%" }
                let kcals = all.filter { $0.unit == "kcal" || $0.unit == "cal" }
                let kjs = all.filter { $0.unit == "kj" }
                if !kcals.isEmpty {
                    out.kcal = pick(kcals, column)
                } else if !kjs.isEmpty {
                    out.kcal = pick(kjs, column).map { $0 / kJPerKcal }
                    kJOnlyLine = i
                } else if all.isEmpty, i + 1 < lines.count {
                    // "Calories" alone, with the big "230" on the next line.
                    let next = normalise(lines[i + 1])
                    if next.first?.isNumber == true, let v = tokens(in: Substring(next)).first, v.unit != "%" {
                        let kJ = v.unit == "kj"
                        out.kcal = kJ ? v.value / kJPerKcal : v.value
                    }
                } else if !all.isEmpty {
                    let v = pick(all, column)
                    let kJ = line.contains("kj") && !line.contains("kcal")
                    out.kcal = kJ ? v.map { $0 / kJPerKcal } : v
                    if kJ { kJOnlyLine = i }
                }
                continue
            }

            if out.fat == nil, let rest = prefix(line, ["total fat", "fat"]) {
                out.fat = grams(rest, column); continue
            }
            if out.carbs == nil, let rest = prefix(line, ["total carbohydrates", "total carbohydrate", "total carbs", "total carb", "carbohydrates", "carbohydrate", "carbs"]) {
                out.carbs = grams(rest, column); continue
            }
            if out.protein == nil, let rest = prefix(line, ["protein"]) {
                out.protein = grams(rest, column); continue
            }
            if out.fiber == nil, let rest = prefix(line, ["dietary fiber", "dietary fibre", "fiber", "fibre"]) {
                out.fiber = grams(rest, column); continue
            }
            if out.sugar == nil, let rest = prefix(line, ["total sugars", "sugars", "sugar"]) {
                out.sugar = grams(rest, column); continue
            }
            if out.sodiumMg == nil, let rest = prefix(line, ["sodium"]) {
                let ts = tokens(in: rest).filter { $0.unit != "%" }
                let mg = ts.filter { $0.unit == "mg" }
                let g = ts.filter { $0.unit == "g" }
                if !mg.isEmpty { out.sodiumMg = pick(mg, column) }
                else if !g.isEmpty { out.sodiumMg = pick(g, column).map { $0 * 1000 } }
                else { out.sodiumMg = pick(ts, column) }
                continue
            }
        }
        return out
    }

    // MARK: Helpers

    private static func serving(_ g: Double) -> Double? { g.isFinite && g >= 1 && g <= 5000 ? g : nil }

    /// Lowercased, trimmed, without list markers and "of which" / "includes" lead-ins.
    private static func normalise(_ raw: String) -> String {
        var s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "-•·*– \t"))
        for lead in ["of which", "incl."] where s.hasPrefix(lead) {
            s = String(s.dropFirst(lead.count)).trimmingCharacters(in: CharacterSet(charactersIn: " :-\t"))
        }
        return fixDigitConfusions(s)
    }

    /// OCR reads 0 as o and 1 as l, i or |. Next to a digit ("1og", "23o", "l2g") those letters are
    /// digits; elsewhere ("total", "sodium") they are left alone. "12oz" keeps its "oz".
    static func fixDigitConfusions(_ s: String) -> String {
        var c = Array(s)
        func digit(_ i: Int) -> Bool { i >= 0 && i < c.count && c[i].isASCII && c[i].isNumber }
        var changed = true
        while changed {
            changed = false
            for i in c.indices where digit(i - 1) || digit(i + 1) {
                switch c[i] {
                case "o" where !(i + 1 < c.count && c[i + 1] == "z"):
                    c[i] = "0"; changed = true
                case "l", "i", "|":
                    c[i] = "1"; changed = true
                default: break
                }
            }
        }
        return String(c)
    }

    /// The text after the first keyword found anywhere in the line.
    private static func after(_ line: String, any keys: [String]) -> Substring? {
        for k in keys { if let r = line.range(of: k) { return line[r.upperBound...] } }
        return nil
    }

    /// The text after a leading keyword that ends at a word boundary.
    private static func prefix(_ line: String, _ keys: [String]) -> Substring? {
        for k in keys where line.hasPrefix(k) {
            let rest = line.dropFirst(k.count)
            if let c = rest.first, c.isLetter { continue }
            return rest
        }
        return nil
    }

    private static func grams(_ rest: Substring, _ column: Int) -> Double? {
        let ts = tokens(in: rest).filter { $0.unit != "%" }
        let g = ts.filter { $0.unit == "g" }
        if !g.isEmpty { return pick(g, column) }
        let mg = ts.filter { $0.unit == "mg" }
        if !mg.isEmpty, ts.allSatisfy({ $0.unit == "mg" }) { return pick(mg, column).map { $0 / 1000 } }
        return pick(ts.filter { $0.unit.isEmpty }, column)
    }

    private static func pick(_ ts: [Token], _ column: Int) -> Double? {
        let t = column < ts.count ? ts[column] : ts.first
        guard let v = t?.value, v.isFinite, v >= 0 else { return nil }
        return v
    }

    /// Numbers with the unit that follows them ("8g" → 8 g, "1,046 kj" → 1046 kj, "5,5g" → 5.5 g).
    private static func tokens(in text: Substring) -> [Token] {
        let chars = Array(text)
        var out: [Token] = []
        var i = 0
        while i < chars.count {
            guard chars[i].isASCII, chars[i].isNumber else { i += 1; continue }
            // A digit glued to letters before it ("b12") is not a value.
            if i > 0, chars[i - 1].isLetter { while i < chars.count, chars[i].isNumber { i += 1 }; continue }
            var num = ""
            while i < chars.count {
                let c = chars[i]
                if c.isASCII, c.isNumber { num.append(c); i += 1; continue }
                if c == "." || c == ",", i + 1 < chars.count, chars[i + 1].isASCII, chars[i + 1].isNumber,
                   !num.contains(".") {
                    // "1,046" (three digits after the comma, ≤ 3 before) is a thousands separator.
                    var digitsAfter = 0
                    while i + 1 + digitsAfter < chars.count, chars[i + 1 + digitsAfter].isASCII,
                          chars[i + 1 + digitsAfter].isNumber { digitsAfter += 1 }
                    if c == ",", digitsAfter == 3, num.count <= 3 { i += 1; continue }
                    num.append("."); i += 1; continue
                }
                break
            }
            var j = i
            while j < chars.count, chars[j] == " " { j += 1 }
            var unit = ""
            if j < chars.count, chars[j] == "%" {
                unit = "%"
            } else {
                var k = j
                while k < chars.count, chars[k].isLetter, unit.count < 5 { unit.append(chars[k]); k += 1 }
                if k < chars.count, chars[k].isLetter { unit = "" } // a word, not a unit
            }
            if !["g", "mg", "kcal", "cal", "kj", "%", "mcg"].contains(unit) { unit = "" }
            if num.count <= 7, let v = Double(num), v.isFinite { out.append(Token(value: v, unit: unit)) }
        }
        return out
    }
}
