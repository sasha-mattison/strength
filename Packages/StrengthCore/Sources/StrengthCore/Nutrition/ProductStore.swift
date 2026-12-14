import Foundation
import GRDB

/// Canonical barcode form shared by the app DB, `ProductStore` and `scripts/build-off.py`.
public enum Barcode {
    /// Digits only; a 12-digit UPC-A gets a leading 0 (its EAN-13 form), a 14-digit GTIN with a
    /// leading 0 loses it. 8 and 13 digits are kept; anything else is nil. Keep in step with
    /// `normalized` in scripts/build-off.py.
    public static func normalized(_ code: String) -> String? {
        var digits = code.filter(\.isASCII).filter(\.isNumber)
        if digits.count == 14, digits.hasPrefix("0") { digits.removeFirst() }
        if digits.count == 12 { digits = "0" + digits }
        return digits.count == 8 || digits.count == 13 ? digits : nil
    }

    /// The forms a stored barcode may take for `code`: the canonical one and, for an EAN-13 with a
    /// leading 0, the 12-digit UPC-A.
    static func variants(_ code: String) -> [String] {
        guard let n = normalized(code) else { return [] }
        return n.count == 13 && n.hasPrefix("0") ? [n, String(n.dropFirst())] : [n]
    }

    /// Expands an 8-digit UPC-E (number system 0 or 1) to its 12-digit UPC-A, or nil.
    public static func expandUPCE(_ code: String) -> String? {
        let d = Array(code.filter(\.isASCII).filter(\.isNumber))
        guard d.count == 8, d[0] == "0" || d[0] == "1" else { return nil }
        let (ns, m, check) = (String(d[0]), d[1...6].map(String.init), String(d[7]))
        let body: String
        switch m[5] {
        case "0", "1", "2": body = m[0] + m[1] + m[5] + "0000" + m[2] + m[3] + m[4]
        case "3": body = m[0] + m[1] + m[2] + "00000" + m[3] + m[4]
        case "4": body = m[0] + m[1] + m[2] + m[3] + "00000" + m[4]
        default: body = m[0] + m[1] + m[2] + m[3] + m[4] + "0000" + m[5]
        }
        return ns + body + check
    }
}

/// The downloaded Open Food Facts product table (built by scripts/build-off.py), opened read-only.
public final class ProductStore: Sendable {
    private let queue: DatabaseQueue

    public init(url: URL) throws {
        var config = Configuration()
        config.readonly = true
        queue = try DatabaseQueue(path: url.path, configuration: config)
    }

    /// The product as an unsaved food (`id` nil, `source` .off), or nil when absent or unusable
    /// (no name, or kcal, protein, carbs or fat missing or out of range: values are never invented).
    public func food(barcode: String) throws -> Food? {
        let keys = Barcode.variants(barcode)
        guard !keys.isEmpty else { return nil }
        return try queue.read { db in
            let marks = keys.map { _ in "?" }.joined(separator: ",")
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM product WHERE barcode IN (\(marks)) LIMIT 1",
                                             arguments: StatementArguments(keys)) else { return nil }
            func value(_ col: String, _ range: ClosedRange<Double>) -> Double? {
                guard let v: Double = row[col], v.isFinite, range.contains(v) else { return nil }
                return v
            }
            let name = (row["name"] as String?)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty, let kcal = value("kcal", 0...1000), let protein = value("protein", 0...100),
                  let carbs = value("carbs", 0...100), let fat = value("fat", 0...100) else { return nil }
            let brand = (row["brand"] as String?).flatMap { $0.isEmpty ? nil : $0 }
            let label = (row["servingLabel"] as String?).flatMap { $0.isEmpty ? nil : String($0.prefix(60)) }
            return Food(name: String(name.prefix(200)), brand: brand, barcode: (row["barcode"] as String?).flatMap(Barcode.normalized),
                        source: .off, kcal: kcal,
                        protein: protein, carbs: carbs, fat: fat,
                        fiber: value("fiber", 0...100), sugar: value("sugar", 0...100),
                        sodiumMg: value("sodiumMg", 0...100_000),
                        servingGrams: value("servingGrams", 0.1...5000), servingLabel: label)
        }
    }
}

extension AppDatabase {
    /// A saved food with this barcode (UPC-A and EAN-13 forms match). Custom and label foods win,
    /// then the newest.
    public func food(barcode: String) throws -> Food? {
        let keys = Barcode.variants(barcode)
        guard !keys.isEmpty else { return nil }
        let marks = keys.map { _ in "?" }.joined(separator: ",")
        return try writer.read { db in
            try Food.fetchOne(db, sql: """
                SELECT * FROM food WHERE barcode IN (\(marks))
                ORDER BY source IN ('custom', 'label') DESC, id DESC LIMIT 1
                """, arguments: StatementArguments(keys))
        }
    }

    /// Lookup order for a scanned barcode: saved foods (custom, label, previously logged), then the
    /// product data if installed. An OFF product is returned unsaved; `addEntry(_:saving:)` stores it.
    /// A UPC-E scan is tried expanded to UPC-A first, then as scanned.
    public func lookupBarcode(_ code: String, products: ProductStore?, isUPCE: Bool = false) throws -> Food? {
        let codes = isUPCE ? [Barcode.expandUPCE(code), code].compactMap { $0 } : [code]
        for c in codes { if let f = try food(barcode: c) { return f } }
        for c in codes { if let f = try products?.food(barcode: c) { return f } }
        return nil
    }
}
