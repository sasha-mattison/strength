import Foundation
import GRDB

public struct TemplateRow: Identifiable, Hashable, Sendable {
    public var id: Int64 { item.id ?? -1 }
    public var item: TemplateItem
    public var exercise: Exercise
}

public struct SessionRow: Identifiable, Hashable, Sendable {
    public var id: Int64 { item.id ?? -1 }
    public var item: SessionItem
    public var exercise: Exercise
    public var sets: [SetEntry]
}

public struct DaySummary: Identifiable, Hashable, Sendable {
    public var id: Int64 { day.id ?? -1 }
    public var day: Day
    public var lastDone: Date?
    public var exerciseCount: Int
}

public struct SessionSummary: Identifiable, Hashable, Sendable {
    public var id: Int64 { session.id ?? -1 }
    public var session: WorkoutSession
    public var volume: Double
    public var workingSets: Int
    public var strain: Int
}

public struct E1RMPoint: Identifiable, Hashable, Sendable {
    public var id: Date { date }
    public var date: Date
    public var e1RM: Double
}

public struct ExportRow: Sendable {
    public var session: WorkoutSession
    public var exercise: Exercise
    public var set: SetEntry
}

// MARK: - Exercises

extension AppDatabase {
    /// `limit` nil returns every match (the library is under 1,000 rows).
    public func searchExercises(query: String, equipment: String? = nil, limit: Int? = nil) throws -> [Exercise] {
        try writer.read { db in
            var request = Exercise.all()
            let q = query.trimmingCharacters(in: .whitespaces)
            // Each word must match the name or a primary muscle ("chest fly", "triceps cable").
            for word in q.split(separator: " ") {
                let pattern = "%\(word)%"
                request = request.filter(Column("name").like(pattern) || Column("primaryMuscles").like(pattern))
            }
            if let equipment { request = request.filter(Column("equipment") == equipment) }
            request = request.order(Column("isCustom").desc, Column("name").collating(.localizedCaseInsensitiveCompare))
            if let limit { request = request.limit(limit) }
            return try request.fetchAll(db)
        }
    }

    public func equipmentKinds() throws -> [String] {
        try writer.read { db in
            try String.fetchAll(db, sql: "SELECT DISTINCT equipment FROM exercise WHERE equipment IS NOT NULL ORDER BY equipment")
        }
    }

    public func exercise(id: String) throws -> Exercise? {
        try writer.read { try Exercise.fetchOne($0, key: id) }
    }

    public func exercisesByID() throws -> [String: Exercise] {
        try writer.read { db in
            Dictionary(uniqueKeysWithValues: try Exercise.fetchAll(db).map { ($0.id, $0) })
        }
    }

    public func saveExercise(_ exercise: Exercise) throws {
        var ex = exercise
        ex.increment = ex.increment.isFinite ? min(max(ex.increment, 0), Input.maxIncrement) : 0
        try writer.write { try ex.save($0) }
    }

    @discardableResult
    public func createCustomExercise(name: String, equipment: String?, isBodyweight: Bool, countDouble: Bool, isolation: Bool) throws -> Exercise {
        let ex = Exercise(
            id: "custom-\(UUID().uuidString)", name: name, equipment: equipment,
            mechanic: isolation ? "isolation" : "compound", category: "strength", isCustom: true,
            restSeconds: isolation ? 90 : 120, countDouble: countDouble, isBodyweight: isBodyweight)
        try writer.write { try ex.insert($0) }
        return ex
    }

    /// Exercises with at least one logged working set, for charts and stats.
    public func loggedExercises() throws -> [Exercise] {
        try writer.read { db in
            try Exercise.fetchAll(db, sql: """
                SELECT exercise.* FROM exercise
                WHERE id IN (SELECT DISTINCT exerciseId FROM setEntry WHERE completed = 1 AND setType IN ('working', 'failure', 'drop'))
                ORDER BY name
                """)
        }
    }
}

// MARK: - Days & templates

extension AppDatabase {
    public func daySummaries() throws -> [DaySummary] {
        try writer.read { db in
            let days = try Day.order(Column("sortOrder"), Column("id")).fetchAll(db)
            return try days.map { day in
                let last = try Date.fetchOne(db, sql: """
                    SELECT MAX(startedAt) FROM workoutSession WHERE dayId = ? AND endedAt IS NOT NULL
                    """, arguments: [day.id])
                let count = try TemplateItem.filter(Column("dayId") == day.id).fetchCount(db)
                return DaySummary(day: day, lastDone: last, exerciseCount: count)
            }
        }
    }

    @discardableResult
    public func addDay(name: String) throws -> Day {
        try writer.write { db in
            let next = (try Int.fetchOne(db, sql: "SELECT MAX(sortOrder) FROM day") ?? -1) + 1
            var day = Day(name: name, sortOrder: next)
            try day.insert(db)
            return day
        }
    }

    public func renameDay(id: Int64, to name: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE day SET name = ? WHERE id = ?", arguments: [name, id])
        }
    }

    public func deleteDay(id: Int64) throws {
        _ = try writer.write { try Day.deleteOne($0, key: id) }
    }

    public func reorderDays(_ ids: [Int64]) throws {
        try writer.write { db in
            for (i, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE day SET sortOrder = ? WHERE id = ?", arguments: [i, id])
            }
        }
    }

    public func templateRows(dayId: Int64) throws -> [TemplateRow] {
        try writer.read { db in
            let items = try TemplateItem.filter(Column("dayId") == dayId).order(Column("sortOrder"), Column("id")).fetchAll(db)
            return try items.compactMap { item in
                guard let ex = try Exercise.fetchOne(db, key: item.exerciseId) else { return nil }
                return TemplateRow(item: item, exercise: ex)
            }
        }
    }

    public func addTemplateItem(dayId: Int64, exerciseId: String, sets: Int = 3) throws {
        try writer.write { db in
            let next = (try Int.fetchOne(db, sql: "SELECT MAX(sortOrder) FROM templateItem WHERE dayId = ?", arguments: [dayId]) ?? -1) + 1
            var item = TemplateItem(dayId: dayId, exerciseId: exerciseId, sortOrder: next, sets: sets)
            try item.insert(db)
        }
    }

    public func updateTemplateItem(_ item: TemplateItem) throws {
        try writer.write { try item.update($0) }
    }

    public func deleteTemplateItem(id: Int64) throws {
        try writer.write { db in
            try Self.unlink(db, table: "templateItem", parent: "dayId", id: id)
            _ = try TemplateItem.deleteOne(db, key: id)
        }
    }

    public func reorderTemplateItems(_ ids: [Int64]) throws {
        try writer.write { db in
            for (i, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE templateItem SET sortOrder = ? WHERE id = ?", arguments: [i, id])
            }
        }
    }
}

// MARK: - Sessions

extension AppDatabase {
    public func openSession() throws -> WorkoutSession? {
        try writer.read { db in
            try WorkoutSession.filter(Column("endedAt") == nil).order(Column("startedAt").desc).fetchOne(db)
        }
    }

    /// Starts a session from a day's template (or empty when `day` is nil). Every exercise gets its
    /// planned sets up front, pre-filled from the last time it was performed.
    @discardableResult
    public func startSession(day: Day?, unit: WeightUnit = .lb, at date: Date = .now) throws -> WorkoutSession {
        try writer.write { db in
            var session = WorkoutSession(dayId: day?.id, dayName: day?.name ?? "Workout", startedAt: date)
            try session.insert(db)
            if let dayId = day?.id {
                let items = try TemplateItem.filter(Column("dayId") == dayId).order(Column("sortOrder"), Column("id")).fetchAll(db)
                for (i, t) in items.enumerated() {
                    var si = SessionItem(sessionId: session.id!, exerciseId: t.exerciseId, sortOrder: i,
                                         plannedSets: t.sets, supersetGroup: t.supersetGroup)
                    try si.insert(db)
                    try Self.createPlannedSets(db, item: si, count: t.sets, unit: unit, at: date)
                }
            }
            return session
        }
    }

    /// Planned (uncompleted) sets for a slot: last time's warm-ups, then `count` main sets copying
    /// last time's type/weight/reps by position. Blank (0/0) when there's no history.
    static func createPlannedSets(_ db: Database, item: SessionItem, count: Int, unit: WeightUnit, at date: Date = .now) throws {
        let previous = try lastSets(db, exerciseId: item.exerciseId, excludingSession: item.sessionId)
        let warmups = previous.filter { $0.setType == .warmup }
        let main = previous.filter { $0.setType != .warmup }
        var index = (try Int.fetchOne(db, sql: "SELECT MAX(setIndex) FROM setEntry WHERE sessionItemId = ?", arguments: [item.id]) ?? -1) + 1

        func insert(_ type: SetType, _ weight: Double, _ unit: WeightUnit, _ reps: Int) throws {
            var e = SetEntry(sessionId: item.sessionId, sessionItemId: item.id!, exerciseId: item.exerciseId,
                             setIndex: index, weight: weight, unit: unit, reps: reps, setType: type,
                             completed: false, loggedAt: date)
            try e.insert(db)
            index += 1
        }

        for w in warmups { try insert(.warmup, w.weight, w.unit, w.reps) }
        for i in 0..<max(count, 1) {
            if let p = i < main.count ? main[i] : main.last {
                try insert(i < main.count ? p.setType : .working, p.weight, p.unit, p.reps)
            } else {
                try insert(.working, 0, unit, 0)
            }
        }
    }

    /// Completed sets from the most recent other session that included this exercise.
    static func lastSets(_ db: Database, exerciseId: String, excludingSession sessionId: Int64?) throws -> [SetEntry] {
        guard let lastSession = try Int64.fetchOne(db, sql: """
            SELECT s.id FROM workoutSession s
            JOIN setEntry e ON e.sessionId = s.id
            WHERE e.exerciseId = ? AND e.completed = 1 AND s.id IS NOT ?
            ORDER BY s.startedAt DESC LIMIT 1
            """, arguments: [exerciseId, sessionId]) else { return [] }
        return try SetEntry
            .filter(Column("sessionId") == lastSession && Column("exerciseId") == exerciseId && Column("completed") == true)
            .order(Column("setIndex"), Column("id"))
            .fetchAll(db)
    }

    /// Finishes a workout: optionally saves its structure to the template, drops sets that were
    /// never completed, and records RPE and end time.
    public func finishSession(id: Int64, rpe: Int? = nil, updateTemplate: Bool = false, at date: Date = .now) throws {
        try writer.write { db in
            if updateTemplate { try Self.saveToTemplate(db, sessionId: id) }
            try db.execute(sql: "DELETE FROM setEntry WHERE sessionId = ? AND completed = 0", arguments: [id])
            try db.execute(sql: "UPDATE workoutSession SET endedAt = ?, rpe = ? WHERE id = ?", arguments: [date, rpe, id])
        }
    }

    public func deleteSession(id: Int64) throws {
        _ = try writer.write { try WorkoutSession.deleteOne($0, key: id) }
    }

    /// Saves a session. If its start time moved, its sets' logged times move by the same amount,
    /// so exports and records keep matching the workout's date.
    public func updateSession(_ session: WorkoutSession) throws {
        try writer.write { db in
            if let id = session.id, let old = try WorkoutSession.fetchOne(db, key: id) {
                let delta = session.startedAt.timeIntervalSince(old.startedAt)
                if delta != 0 {
                    for var set in try SetEntry.filter(Column("sessionId") == id).fetchAll(db) {
                        set.loggedAt = set.loggedAt.addingTimeInterval(delta)
                        try set.update(db)
                    }
                }
            }
            try session.update(db)
        }
    }

    public func session(id: Int64) throws -> WorkoutSession? {
        try writer.read { try WorkoutSession.fetchOne($0, key: id) }
    }

    public func sessionRows(sessionId: Int64) throws -> [SessionRow] {
        try writer.read { db in
            let items = try SessionItem.filter(Column("sessionId") == sessionId).order(Column("sortOrder"), Column("id")).fetchAll(db)
            return try items.compactMap { item in
                guard let ex = try Exercise.fetchOne(db, key: item.exerciseId) else { return nil }
                let sets = try SetEntry.filter(Column("sessionItemId") == item.id).order(Column("setIndex"), Column("id")).fetchAll(db)
                return SessionRow(item: item, exercise: ex, sets: sets)
            }
        }
    }

    public func addSessionItem(sessionId: Int64, exerciseId: String, sets: Int = 3, unit: WeightUnit = .lb) throws {
        try writer.write { db in
            let next = (try Int.fetchOne(db, sql: "SELECT MAX(sortOrder) FROM sessionItem WHERE sessionId = ?", arguments: [sessionId]) ?? -1) + 1
            var item = SessionItem(sessionId: sessionId, exerciseId: exerciseId, sortOrder: next, plannedSets: sets)
            try item.insert(db)
            try Self.createPlannedSets(db, item: item, count: sets, unit: unit)
        }
    }

    /// Replaces the exercise in a slot. If sets were already completed in the slot, they keep their
    /// exercise and the new exercise is inserted as a new slot right after it instead.
    public func swapSessionItem(id: Int64, to exerciseId: String, unit: WeightUnit = .lb) throws {
        try writer.write { db in
            guard var item = try SessionItem.fetchOne(db, key: id) else { return }
            let completed = try SetEntry.filter(Column("sessionItemId") == id && Column("completed") == true).fetchCount(db)
            let mainCount = try SetEntry.filter(Column("sessionItemId") == id && Column("setType") != SetType.warmup.rawValue).fetchCount(db)
            if completed == 0 {
                try SetEntry.filter(Column("sessionItemId") == id).deleteAll(db)
                item.exerciseId = exerciseId
                try item.update(db)
                try Self.createPlannedSets(db, item: item, count: max(mainCount, 1), unit: unit)
            } else {
                try db.execute(sql: "UPDATE sessionItem SET sortOrder = sortOrder + 1 WHERE sessionId = ? AND sortOrder > ?",
                               arguments: [item.sessionId, item.sortOrder])
                var added = SessionItem(sessionId: item.sessionId, exerciseId: exerciseId,
                                        sortOrder: item.sortOrder + 1, plannedSets: item.plannedSets)
                try added.insert(db)
                try Self.createPlannedSets(db, item: added, count: item.plannedSets, unit: unit)
            }
        }
    }

    public func setSessionItemSkipped(id: Int64, skipped: Bool) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE sessionItem SET skipped = ? WHERE id = ?", arguments: [skipped, id])
        }
    }

    public func deleteSessionItem(id: Int64) throws {
        try writer.write { db in
            try Self.unlink(db, table: "sessionItem", parent: "sessionId", id: id)
            _ = try SessionItem.deleteOne(db, key: id)
        }
    }

    public func reorderSessionItems(_ ids: [Int64]) throws {
        try writer.write { db in
            for (i, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE sessionItem SET sortOrder = ? WHERE id = ?", arguments: [i, id])
            }
        }
    }

    // MARK: Supersets (shared by session and template items)

    public func linkSessionItemWithNext(id: Int64) throws {
        try writer.write { try Self.linkWithNext($0, table: "sessionItem", parent: "sessionId", id: id) }
    }

    public func unlinkSessionItem(id: Int64) throws {
        try writer.write { try Self.unlink($0, table: "sessionItem", parent: "sessionId", id: id) }
    }

    /// Splits this item's group between it and the next item.
    public func unlinkSessionItemFromNext(id: Int64) throws {
        try writer.write { try Self.splitAfter($0, table: "sessionItem", parent: "sessionId", id: id) }
    }

    public func unlinkTemplateItemFromNext(id: Int64) throws {
        try writer.write { try Self.splitAfter($0, table: "templateItem", parent: "dayId", id: id) }
    }

    public func linkTemplateItemWithNext(id: Int64) throws {
        try writer.write { try Self.linkWithNext($0, table: "templateItem", parent: "dayId", id: id) }
    }

    public func unlinkTemplateItem(id: Int64) throws {
        try writer.write { try Self.unlink($0, table: "templateItem", parent: "dayId", id: id) }
    }

    /// Puts an item and the one after it in the same superset group (merging groups if needed).
    static func linkWithNext(_ db: Database, table: String, parent: String, id: Int64) throws {
        guard let row = try Row.fetchOne(db, sql: "SELECT \(parent) AS p, sortOrder, supersetGroup FROM \(table) WHERE id = ?", arguments: [id]) else { return }
        let p: Int64 = row["p"]
        let order: Int = row["sortOrder"]
        guard let next = try Row.fetchOne(db, sql: """
            SELECT id, supersetGroup FROM \(table) WHERE \(parent) = ? AND (sortOrder > ? OR (sortOrder = ? AND id > ?))
            ORDER BY sortOrder, id LIMIT 1
            """, arguments: [p, order, order, id]) else { return }
        let nextId: Int64 = next["id"]
        let mine: Int? = row["supersetGroup"]
        let theirs: Int? = next["supersetGroup"]
        let group = try mine ?? theirs ?? ((Int.fetchOne(db, sql: "SELECT MAX(supersetGroup) FROM \(table) WHERE \(parent) = ?", arguments: [p]) ?? 0) + 1)
        try db.execute(sql: "UPDATE \(table) SET supersetGroup = ? WHERE id IN (?, ?)", arguments: [group, id, nextId])
        if let theirs, theirs != group {
            try db.execute(sql: "UPDATE \(table) SET supersetGroup = ? WHERE \(parent) = ? AND supersetGroup = ?", arguments: [group, p, theirs])
        }
    }

    /// Splits a group between `id` and the item after it: later members get a new group id.
    /// Either half left with a single member is dissolved.
    static func splitAfter(_ db: Database, table: String, parent: String, id: Int64) throws {
        guard let row = try Row.fetchOne(db, sql: "SELECT \(parent) AS p, supersetGroup FROM \(table) WHERE id = ?", arguments: [id]),
              let group: Int = row["supersetGroup"] else { return }
        let p: Int64 = row["p"]
        let members = try Int64.fetchAll(db, sql: "SELECT id FROM \(table) WHERE \(parent) = ? AND supersetGroup = ? ORDER BY sortOrder, id", arguments: [p, group])
        guard let index = members.firstIndex(of: id), index + 1 < members.count else { return }
        let before = Array(members[...index])
        let after = Array(members[(index + 1)...])
        let newGroup = (try Int.fetchOne(db, sql: "SELECT MAX(supersetGroup) FROM \(table) WHERE \(parent) = ?", arguments: [p]) ?? group) + 1
        for (ids, g) in [(before, group), (after, newGroup)] {
            let value: Int? = ids.count < 2 ? nil : g
            for itemId in ids {
                try db.execute(sql: "UPDATE \(table) SET supersetGroup = ? WHERE id = ?", arguments: [value, itemId])
            }
        }
    }

    /// Removes an item from its group; a group left with one member is dissolved.
    static func unlink(_ db: Database, table: String, parent: String, id: Int64) throws {
        guard let row = try Row.fetchOne(db, sql: "SELECT \(parent) AS p, supersetGroup FROM \(table) WHERE id = ?", arguments: [id]),
              let group: Int = row["supersetGroup"] else { return }
        let p: Int64 = row["p"]
        try db.execute(sql: "UPDATE \(table) SET supersetGroup = NULL WHERE id = ?", arguments: [id])
        let remaining = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table) WHERE \(parent) = ? AND supersetGroup = ?", arguments: [p, group]) ?? 0
        if remaining < 2 {
            try db.execute(sql: "UPDATE \(table) SET supersetGroup = NULL WHERE \(parent) = ? AND supersetGroup = ?", arguments: [p, group])
        }
    }

    // MARK: Template sync

    /// Structure of a template or session: exercise, number of non-warm-up sets, linked to next.
    private struct Shape: Equatable {
        var exerciseId: String
        var sets: Int
        var linkedToNext: Bool
    }

    private static func shapes<T>(_ items: [T], exercise: (T) -> String, sets: (T) -> Int, group: (T) -> Int?) -> [Shape] {
        items.enumerated().map { i, item in
            let g = group(item)
            let next = i + 1 < items.count ? group(items[i + 1]) : nil
            return Shape(exerciseId: exercise(item), sets: sets(item), linkedToNext: g != nil && g == next)
        }
    }

    private static func sessionShape(_ db: Database, sessionId: Int64) throws -> (items: [SessionItem], shape: [Shape]) {
        let items = try SessionItem.filter(Column("sessionId") == sessionId).order(Column("sortOrder"), Column("id")).fetchAll(db)
        var counts: [Int64: Int] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT sessionItemId, COUNT(*) AS n FROM setEntry WHERE sessionId = ? AND setType != 'warmup' GROUP BY sessionItemId
            """, arguments: [sessionId]) {
            counts[row["sessionItemId"]] = row["n"]
        }
        let shape = shapes(items, exercise: \.exerciseId, sets: { max(counts[$0.id ?? -1] ?? $0.plannedSets, 1) }, group: \.supersetGroup)
        return (items, shape)
    }

    /// Whether the session's exercises, set counts or supersets differ from its day's template.
    public func sessionDiffersFromTemplate(sessionId: Int64) throws -> Bool {
        try writer.read { db in
            guard let session = try WorkoutSession.fetchOne(db, key: sessionId), let dayId = session.dayId else { return false }
            let template = try TemplateItem.filter(Column("dayId") == dayId).order(Column("sortOrder"), Column("id")).fetchAll(db)
            let templateShape = Self.shapes(template, exercise: \.exerciseId, sets: \.sets, group: \.supersetGroup)
            return try Self.sessionShape(db, sessionId: sessionId).shape != templateShape
        }
    }

    /// Overwrites the day's template with this session's exercises, set counts and supersets.
    /// Skipped exercises are kept: skipping only affects the session.
    public func saveSessionToTemplate(sessionId: Int64) throws {
        try writer.write { try Self.saveToTemplate($0, sessionId: sessionId) }
    }

    static func saveToTemplate(_ db: Database, sessionId: Int64) throws {
        guard let session = try WorkoutSession.fetchOne(db, key: sessionId), let dayId = session.dayId else { return }
        let (items, shape) = try sessionShape(db, sessionId: sessionId)
        try TemplateItem.filter(Column("dayId") == dayId).deleteAll(db)
        for (i, (si, s)) in zip(items, shape).enumerated() {
            var t = TemplateItem(dayId: dayId, exerciseId: si.exerciseId, sortOrder: i, sets: s.sets, supersetGroup: si.supersetGroup)
            try t.insert(db)
        }
    }
}

// MARK: - Sets

extension AppDatabase {
    /// Marks a set done, stamps its time, auto-fills blank sets of the same type after it in the
    /// same exercise (so a warm-up never fills working sets), and returns any PRs it set.
    @discardableResult
    public func completeSet(id: Int64, at date: Date = .now) throws -> PRFlags {
        try writer.write { db in
            guard var set = try SetEntry.fetchOne(db, key: id) else { return [] }
            set.completed = true
            set.loggedAt = date
            try set.update(db)
            try db.execute(sql: """
                UPDATE setEntry SET weight = ?, unit = ?, reps = ?
                WHERE sessionItemId = ? AND setIndex > ? AND completed = 0 AND weight = 0 AND reps = 0 AND setType = ?
                """, arguments: [set.weight, set.unit, set.reps, set.sessionItemId, set.setIndex, set.setType])
            let prior = try SetEntry
                .filter(Column("exerciseId") == set.exerciseId && Column("completed") == true && Column("id") != id)
                .fetchAll(db)
            return Calc.prs(for: set, prior: prior)
        }
    }

    public func uncompleteSet(id: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE setEntry SET completed = 0 WHERE id = ?", arguments: [id])
        }
    }

    /// Adds a planned set to a slot, copying the last set's numbers.
    public func addSet(sessionItemId: Int64, unit: WeightUnit = .lb) throws {
        try writer.write { db in
            guard let item = try SessionItem.fetchOne(db, key: sessionItemId) else { return }
            let last = try SetEntry.filter(Column("sessionItemId") == sessionItemId).order(Column("setIndex").desc).fetchOne(db)
            var e = SetEntry(
                sessionId: item.sessionId, sessionItemId: sessionItemId, exerciseId: item.exerciseId,
                setIndex: (last?.setIndex ?? -1) + 1, weight: last?.weight ?? 0, unit: last?.unit ?? unit,
                reps: last?.reps ?? 0, setType: last?.setType == .warmup || last == nil ? .working : last!.setType,
                completed: false)
            try e.insert(db)
        }
    }

    /// Saves a completed set directly (used by tests and imports).
    @discardableResult
    public func logSet(_ set: SetEntry) throws -> (SetEntry, PRFlags) {
        try writer.write { db in
            let prior = try SetEntry.filter(Column("exerciseId") == set.exerciseId && Column("completed") == true).fetchAll(db)
            var saved = Input.sanitize(set)
            try saved.insert(db)
            return (saved, Calc.prs(for: saved, prior: prior))
        }
    }

    public func updateSet(_ set: SetEntry) throws {
        try writer.write { try Input.sanitize(set).update($0) }
    }

    public func deleteSet(id: Int64) throws {
        _ = try writer.write { try SetEntry.deleteOne($0, key: id) }
    }

    /// Completed sets from the most recent other session in which this exercise was performed.
    public func lastPerformance(exerciseId: String, excludingSession sessionId: Int64?) throws -> [SetEntry] {
        try writer.read { try Self.lastSets($0, exerciseId: exerciseId, excludingSession: sessionId) }
    }

    public func sets(exerciseId: String) throws -> [SetEntry] {
        try writer.read { db in
            try SetEntry.filter(Column("exerciseId") == exerciseId && Column("completed") == true)
                .order(Column("loggedAt")).fetchAll(db)
        }
    }

    /// Best hard set per session (by e1RM) for charting.
    public func e1RMHistory(exerciseId: String, unit: WeightUnit) throws -> [E1RMPoint] {
        try writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.startedAt AS date, e.weight, e.unit, e.reps FROM setEntry e
                JOIN workoutSession s ON s.id = e.sessionId
                WHERE e.exerciseId = ? AND e.completed = 1 AND e.setType IN ('working', 'failure', 'drop') AND e.reps > 0
                ORDER BY s.startedAt
                """, arguments: [exerciseId])
            var best: [Date: Double] = [:]
            for row in rows {
                let date: Date = row["date"]
                let unitRaw: String = row["unit"]
                let w = (WeightUnit(rawValue: unitRaw) ?? .lb).convert(row["weight"], to: unit)
                best[date] = max(best[date] ?? 0, Calc.e1RM(weight: w, reps: row["reps"]))
            }
            return best.sorted { $0.key < $1.key }.map { E1RMPoint(date: $0.key, e1RM: $0.value) }
        }
    }

    /// Per-muscle freshness and weekly load from finished workouts.
    public func muscleStatuses(unit: WeightUnit, now: Date = .now) throws -> [MuscleStatus] {
        let start = now.addingTimeInterval(-Double(MuscleModel.lookbackDays) * 86_400)
        let sessions = try completedSessions(from: start)
        let byId = Dictionary(uniqueKeysWithValues: sessions.compactMap { s in s.id.map { ($0, s) } })
        let exercises = try exercisesByID()
        let inputs = try sets(inSessions: Array(byId.keys)).compactMap { set -> MuscleSetInput? in
            guard let s = byId[set.sessionId], let ex = exercises[set.exerciseId] else { return nil }
            return MuscleSetInput(set: set, exercise: ex, sessionDate: s.endedAt ?? s.startedAt, sessionRPE: s.rpe)
        }
        return MuscleModel.statuses(inputs: inputs, unit: unit, now: now)
    }
}

// MARK: - History, stats, export

extension AppDatabase {
    public func completedSessions(from start: Date? = nil, to end: Date? = nil) throws -> [WorkoutSession] {
        try writer.read { db in
            var request = WorkoutSession.filter(Column("endedAt") != nil)
            if let start { request = request.filter(Column("startedAt") >= start) }
            if let end { request = request.filter(Column("startedAt") < end) }
            return try request.order(Column("startedAt").desc).fetchAll(db)
        }
    }

    public func sets(inSessions ids: [Int64]) throws -> [SetEntry] {
        guard !ids.isEmpty else { return [] }
        return try writer.read { db in
            try SetEntry.filter(ids.contains(Column("sessionId")) && Column("completed") == true).fetchAll(db)
        }
    }

    public func sessionSummaries(unit: WeightUnit) throws -> [SessionSummary] {
        let sessions = try completedSessions()
        let sets = try sets(inSessions: sessions.compactMap(\.id))
        let exercises = try exercisesByID()
        let bySession = Dictionary(grouping: sets, by: \.sessionId)
        return sessions.map { s in
            let ss = bySession[s.id ?? -1] ?? []
            return SessionSummary(
                session: s,
                volume: ss.reduce(0) { $0 + Calc.volume($1, exercise: exercises[$1.exerciseId], in: unit) },
                workingSets: ss.filter(\.isHard).count,
                strain: MuscleModel.strain(sets: ss, rpe: s.rpe))
        }
    }

    public func dailyVolumes(unit: WeightUnit) throws -> [Date: Double] {
        let sessions = try completedSessions()
        return Calc.dailyVolumes(
            sessions: sessions, sets: try sets(inSessions: sessions.compactMap(\.id)),
            exercises: try exercisesByID(), unit: unit)
    }

    public func stats(from start: Date?, unit: WeightUnit, now: Date = .now) throws -> StatsSummary {
        let all = try completedSessions()
        let inRange = start.map { s in all.filter { $0.startedAt >= s } } ?? all
        return Calc.summarize(
            sessions: inRange, sets: try sets(inSessions: inRange.compactMap(\.id)),
            exercises: try exercisesByID(), unit: unit,
            allSessionDates: all.map(\.startedAt), now: now)
    }

    public func exportRows() throws -> [ExportRow] {
        let sessions = try completedSessions().reversed()
        let exercises = try exercisesByID()
        let sets = try sets(inSessions: sessions.compactMap(\.id))
        let bySession = Dictionary(grouping: sets, by: \.sessionId)
        var rows: [ExportRow] = []
        for s in sessions {
            for set in (bySession[s.id ?? -1] ?? []).sorted(by: { ($0.loggedAt, $0.setIndex) < ($1.loggedAt, $1.setIndex) }) {
                guard let ex = exercises[set.exerciseId] else { continue }
                rows.append(ExportRow(session: s, exercise: ex, set: set))
            }
        }
        return rows
    }
}
