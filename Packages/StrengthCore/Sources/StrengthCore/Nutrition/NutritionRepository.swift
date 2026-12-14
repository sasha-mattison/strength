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

    /// Inserts (no id) or updates a food and returns it with its id.
    @discardableResult
    public func saveFood(_ food: Food) throws -> Food {
        try writer.write { db in
            var saved = food
            try saved.save(db)
            return saved
        }
    }
}
