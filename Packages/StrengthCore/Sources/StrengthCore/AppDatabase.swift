import Foundation
import GRDB

public final class AppDatabase: @unchecked Sendable {
    public let writer: any DatabaseWriter

    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// The app's persistent database in Application Support (survives re-installs over the same app).
    public static func onDisk() throws -> AppDatabase {
        let dir = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let pool = try DatabasePool(path: dir.appendingPathComponent("strength.sqlite").path)
        return try AppDatabase(pool)
    }

    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }

    // MARK: Schema — never edit a shipped migration; add new ones.

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1") { db in
            try db.create(table: "exercise") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("equipment", .text)
                t.column("mechanic", .text)
                t.column("category", .text)
                t.column("force", .text)
                t.column("primaryMuscles", .text).notNull().defaults(to: "[]")
                t.column("secondaryMuscles", .text).notNull().defaults(to: "[]")
                t.column("instructions", .text).notNull().defaults(to: "[]")
                t.column("isCustom", .boolean).notNull().defaults(to: false)
                t.column("repTarget", .integer).notNull().defaults(to: 8)
                t.column("increment", .double).notNull().defaults(to: 5)
                t.column("incrementUnit", .text).notNull().defaults(to: "lb")
                t.column("restSeconds", .integer).notNull().defaults(to: 120)
                t.column("countDouble", .boolean).notNull().defaults(to: false)
                t.column("isBodyweight", .boolean).notNull().defaults(to: false)
            }
            try db.create(table: "day") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("sortOrder", .integer).notNull()
            }
            try db.create(table: "templateItem") { t in
                t.autoIncrementedPrimaryKey("id")
                t.belongsTo("day", onDelete: .cascade).notNull()
                t.column("exerciseId", .text).notNull().references("exercise", onDelete: .cascade)
                t.column("sortOrder", .integer).notNull()
                t.column("sets", .integer).notNull()
            }
            try db.create(table: "workoutSession") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("dayId", .integer).references("day", onDelete: .setNull).indexed()
                t.column("dayName", .text).notNull()
                t.column("startedAt", .datetime).notNull().indexed()
                t.column("endedAt", .datetime)
            }
            try db.create(table: "sessionItem") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sessionId", .integer).notNull().references("workoutSession", onDelete: .cascade).indexed()
                t.column("exerciseId", .text).notNull().references("exercise")
                t.column("sortOrder", .integer).notNull()
                t.column("plannedSets", .integer).notNull()
                t.column("skipped", .boolean).notNull().defaults(to: false)
            }
            try db.create(table: "setEntry") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sessionId", .integer).notNull().references("workoutSession", onDelete: .cascade).indexed()
                t.column("sessionItemId", .integer).notNull().references("sessionItem", onDelete: .cascade).indexed()
                t.column("exerciseId", .text).notNull().references("exercise").indexed()
                t.column("setIndex", .integer).notNull()
                t.column("weight", .double).notNull()
                t.column("unit", .text).notNull()
                t.column("reps", .integer).notNull()
                t.column("isWarmup", .boolean).notNull().defaults(to: false)
                t.column("isAMRAP", .boolean).notNull().defaults(to: false)
                t.column("note", .text)
                t.column("loggedAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("seedExercises") { db in
            for exercise in try SeedLibrary.load() {
                try exercise.insert(db)
            }
        }

        // v2: set types (AMRAP folds into Failure), planned/completed sets, supersets, session RPE.
        migrator.registerMigration("v2") { db in
            try db.alter(table: "setEntry") { t in
                t.add(column: "setType", .text).notNull().defaults(to: "working")
                t.add(column: "completed", .boolean).notNull().defaults(to: true)
            }
            try db.execute(sql: """
                UPDATE setEntry SET setType = CASE
                    WHEN isWarmup = 1 THEN 'warmup'
                    WHEN isAMRAP = 1 THEN 'failure'
                    ELSE 'working' END
                """)
            try db.alter(table: "setEntry") { t in
                t.drop(column: "isWarmup")
                t.drop(column: "isAMRAP")
            }
            try db.alter(table: "workoutSession") { t in t.add(column: "rpe", .integer) }
            try db.alter(table: "sessionItem") { t in t.add(column: "supersetGroup", .integer) }
            try db.alter(table: "templateItem") { t in t.add(column: "supersetGroup", .integer) }
        }

        // v3: nutrition tracking.
        migrator.registerMigration("v3") { db in
            try db.create(table: "nutritionProfile") { t in
                t.primaryKey("id", .integer)
                t.column("sex", .text).notNull()
                t.column("birthYear", .integer).notNull()
                t.column("heightCm", .double).notNull()
                t.column("activity", .text).notNull()
                t.column("preset", .text).notNull()
                t.column("customKcal", .integer)
                t.column("cutPercent", .double).notNull().defaults(to: -20)
                t.column("bulkPercent", .double).notNull().defaults(to: 10)
                t.column("macroMode", .text).notNull()
                t.column("proteinPerLb", .double).notNull().defaults(to: 1.0)
                t.column("fatPercent", .double).notNull().defaults(to: 25)
                t.column("customProtein", .integer)
                t.column("customCarbs", .integer)
                t.column("customFat", .integer)
                t.column("retargetOnWeighIn", .boolean).notNull().defaults(to: true)
            }
            try db.create(table: "bodyWeight") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("day", .text).notNull().indexed()
                t.column("weight", .double).notNull()
                t.column("unit", .text).notNull()
                t.column("loggedAt", .datetime).notNull()
            }
            try db.create(table: "food") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("brand", .text)
                t.column("barcode", .text).indexed()
                t.column("source", .text).notNull()
                t.column("kcal", .double).notNull()
                t.column("protein", .double).notNull()
                t.column("carbs", .double).notNull()
                t.column("fat", .double).notNull()
                t.column("fiber", .double)
                t.column("sugar", .double)
                t.column("sodiumMg", .double)
                t.column("servingGrams", .double)
                t.column("servingLabel", .text)
            }
            try db.create(table: "foodLogEntry") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("day", .text).notNull().indexed()
                t.column("meal", .text).notNull()
                t.column("foodId", .integer).references("food", onDelete: .setNull)
                t.column("name", .text).notNull()
                t.column("grams", .double).notNull()
                t.column("servingLabel", .text)
                t.column("kcal", .double).notNull()
                t.column("protein", .double).notNull()
                t.column("carbs", .double).notNull()
                t.column("fat", .double).notNull()
                t.column("fiber", .double)
                t.column("sugar", .double)
                t.column("sodiumMg", .double)
                t.column("origin", .text).notNull()
                t.column("estimated", .boolean).notNull().defaults(to: false)
                t.column("loggedAt", .datetime).notNull()
            }
            try db.create(table: "dailyGoal") { t in
                t.primaryKey("day", .text)
                t.column("kcal", .integer).notNull()
                t.column("protein", .integer).notNull()
                t.column("carbs", .integer).notNull()
                t.column("fat", .integer).notNull()
            }
            try db.create(table: "analysisJob") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("day", .text).notNull()
                t.column("meal", .text).notNull()
                t.column("photoPath", .text)
                t.column("text", .text)
                t.column("status", .text).notNull()
                t.column("progress", .double).notNull().defaults(to: 0)
                t.column("resultJSON", .text)
                t.column("error", .text)
                t.column("createdAt", .datetime).notNull()
            }
            // Full-text index over food names, kept in sync with `food` by triggers.
            try db.create(virtualTable: "foodSearch", using: FTS5()) { t in
                t.synchronize(withTable: "food")
                t.tokenizer = .unicode61()
                t.column("name")
            }
        }

        migrator.registerMigration("seedFoods") { db in
            try SeedFoods.insertAll(db)
        }

        return migrator
    }
}

// MARK: - Bundled USDA foods (FoodData Central Foundation + SR Legacy, public domain)

enum SeedFoods {
    struct Raw: Decodable {
        var name: String
        var kcal: Double
        var protein: Double
        var carbs: Double
        var fat: Double
        var fiber: Double?
        var sugar: Double?
        var sodiumMg: Double?
        var servingGrams: Double?
        var servingLabel: String?
    }

    /// One prepared statement, run inside the migration's transaction.
    static func insertAll(_ db: Database) throws {
        guard let url = Bundle.module.url(forResource: "usda-foods", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let raws = try JSONDecoder().decode([Raw].self, from: Data(contentsOf: url))
        let statement = try db.makeStatement(sql: """
            INSERT INTO food (name, source, kcal, protein, carbs, fat, fiber, sugar, sodiumMg, servingGrams, servingLabel)
            VALUES (?, 'usda', ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """)
        for r in raws {
            statement.arguments = [
                r.name, r.kcal, r.protein, r.carbs, r.fat, r.fiber, r.sugar, r.sodiumMg, r.servingGrams, r.servingLabel,
            ]
            try statement.execute()
        }
    }
}

// MARK: - Bundled exercise library (free-exercise-db, Unlicense)

enum SeedLibrary {
    struct Raw: Decodable {
        var id: String
        var name: String
        var force: String?
        var mechanic: String?
        var equipment: String?
        var category: String?
        var primaryMuscles: [String]?
        var secondaryMuscles: [String]?
        var instructions: [String]?
    }

    /// Flat barbell bench press variants get the user's bench rule: 6 reps, +10 lb.
    static let benchIDs: Set<String> = [
        "Barbell_Bench_Press_-_Medium_Grip",
        "Bench_Press_-_Powerlifting",
        "Wide-Grip_Barbell_Bench_Press",
    ]

    static func load() throws -> [Exercise] {
        guard let url = Bundle.module.url(forResource: "exercises", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let raws = try JSONDecoder().decode([Raw].self, from: Data(contentsOf: url))
        return raws.map(makeExercise)
    }

    static func makeExercise(_ r: Raw) -> Exercise {
        let lower = r.name.lowercased()
        let singleArm = ["one arm", "one-arm", "single arm", "single-arm"].contains { lower.contains($0) }
        let isBench = benchIDs.contains(r.id)
        return Exercise(
            id: r.id, name: r.name, equipment: r.equipment, mechanic: r.mechanic,
            category: r.category, force: r.force,
            primaryMuscles: r.primaryMuscles ?? [], secondaryMuscles: r.secondaryMuscles ?? [],
            instructions: r.instructions ?? [], isCustom: false,
            repTarget: isBench ? 6 : 8,
            increment: isBench ? 10 : 5, incrementUnit: .lb,
            restSeconds: r.mechanic == "isolation" ? 90 : 120,
            countDouble: r.equipment == "dumbbell" && !singleArm,
            isBodyweight: r.equipment == "body only"
        )
    }
}
