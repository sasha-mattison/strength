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

        return migrator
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
