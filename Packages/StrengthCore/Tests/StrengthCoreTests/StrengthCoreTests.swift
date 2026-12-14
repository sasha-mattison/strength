import Foundation
import GRDB
import Testing
@testable import StrengthCore

private func set(_ w: Double, _ reps: Int, unit: WeightUnit = .lb, type: SetType = .working, completed: Bool = true,
                 id: Int64? = nil, session: Int64 = 1, ex: String = "x") -> SetEntry {
    SetEntry(id: id, sessionId: session, sessionItemId: 1, exerciseId: ex, setIndex: 0, weight: w, unit: unit,
             reps: reps, setType: type, completed: completed)
}

private let bench = Exercise(id: "bench", name: "Bench", primaryMuscles: ["chest"], secondaryMuscles: ["triceps", "shoulders"], repTarget: 6, increment: 10)
private let curl = Exercise(id: "curl", name: "Curl", equipment: "dumbbell", primaryMuscles: ["biceps"], repTarget: 8, increment: 5, countDouble: true)

@Suite struct CalcTests {
    @Test func volumeCountsOnlyCompletedHardSets() {
        #expect(Calc.volume(set(135, 8), exercise: bench, in: .lb) == 1080)
        #expect(Calc.volume(set(135, 8, type: .failure), exercise: bench, in: .lb) == 1080)
        #expect(Calc.volume(set(95, 12, type: .drop), exercise: bench, in: .lb) == 1140)
        #expect(Calc.volume(set(45, 10, type: .warmup), exercise: bench, in: .lb) == 0)
        #expect(Calc.volume(set(45, 10, type: .cooldown), exercise: bench, in: .lb) == 0)
        #expect(Calc.volume(set(135, 8, completed: false), exercise: bench, in: .lb) == 0)
        #expect(Calc.volume(set(50, 8), exercise: curl, in: .lb) == 800)
    }

    @Test func volumeConvertsMixedUnits() {
        let kg = Calc.volume(set(100, 1, unit: .kg), exercise: bench, in: .lb)
        #expect(abs(kg - 220.462262185) < 0.0001)
        let days = Calc.dailyVolumes(
            sessions: [WorkoutSession(id: 1, dayId: nil, dayName: "Push", startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 60))],
            sets: [set(100, 1, unit: .kg), set(100, 1, unit: .lb)],
            exercises: ["x": Exercise(id: "x", name: "X")], unit: .lb)
        #expect(abs(days.values.first! - 320.462262185) < 0.0001)
    }

    @Test func epley() {
        #expect(Calc.e1RM(weight: 200, reps: 1) == 200)
        #expect(abs(Calc.e1RM(weight: 200, reps: 5) - 233.3333) < 0.001)
        #expect(Calc.e1RM(weight: 200, reps: 0) == 0)
    }

    @Test func prs() {
        let prior = [set(185, 6, id: 1), set(205, 2, id: 2), set(300, 1, completed: false, id: 3)]
        #expect(Calc.prs(for: set(135, 8), prior: []) == [])
        #expect(Calc.prs(for: set(215, 1), prior: prior).contains(.heaviest))
        #expect(Calc.prs(for: set(185, 7), prior: prior) == [.e1RM, .reps])
        #expect(Calc.prs(for: set(185, 6), prior: prior) == [])
        #expect(Calc.prs(for: set(185, 9, type: .warmup), prior: prior) == [])
        #expect(Calc.prs(for: set(100, 1, unit: .kg), prior: prior).contains(.heaviest))
    }

    @Test func doubleProgressionHint() {
        let hit = Calc.suggestion(lastWorking: [set(185, 6), set(185, 6), set(185, 7)], exercise: bench)
        #expect(hit == ProgressionSuggestion(weight: 195, unit: .lb, increased: true))
        let miss = Calc.suggestion(lastWorking: [set(185, 6), set(185, 5)], exercise: bench)
        #expect(miss == ProgressionSuggestion(weight: 185, unit: .lb, increased: false))
        let ignoresOtherTypes = Calc.suggestion(lastWorking: [set(95, 3, type: .warmup), set(185, 6), set(135, 4, type: .drop)], exercise: bench)
        #expect(ignoresOtherTypes?.increased == true)
        let kg = Calc.suggestion(lastWorking: [set(80, 6, unit: .kg)], exercise: bench)
        #expect(kg == ProgressionSuggestion(weight: 84.5, unit: .kg, increased: true))
        #expect(Calc.suggestion(lastWorking: [], exercise: bench) == nil)
    }

    @Test func heatmapLevels() {
        let t = Calc.heatThresholds([100, 200, 300, 400, 500])
        #expect(t == [100, 200, 300, 400])
        #expect(Calc.heatLevel(volume: nil, thresholds: t) == 0)
        #expect(Calc.heatLevel(volume: 0, thresholds: t) == 1)
        #expect(Calc.heatLevel(volume: 250, thresholds: t) == 3)
        #expect(Calc.heatLevel(volume: 500, thresholds: t) == 5)
    }

    @Test func weeklyStreaks() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.firstWeekday = 2
        func d(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + "T12:00:00Z")! }
        let dates = ["2026-11-03", "2026-11-12", "2026-11-17", "2026-12-02", "2026-12-08"].map(d)
        let thisWeek = Calc.weeklyStreaks(dates: dates, now: d("2026-12-09"), calendar: cal)
        #expect(thisWeek.current == 2 && thisWeek.longest == 3)
        #expect(Calc.weeklyStreaks(dates: dates, now: d("2026-12-15"), calendar: cal).current == 2)
        #expect(Calc.weeklyStreaks(dates: dates, now: d("2026-12-22"), calendar: cal).current == 0)
    }

    @Test func csvEscaping() {
        let s = WorkoutSession(id: 1, dayId: nil, dayName: "Push", startedAt: Date(timeIntervalSince1970: 0), rpe: 8)
        var e = set(135, 8, type: .failure)
        e.note = "felt \"easy\", fast"
        e.loggedAt = Date(timeIntervalSince1970: 0)
        let csv = CSVExport.make([ExportRow(session: s, exercise: bench, set: e)], timeZone: TimeZone(identifier: "UTC")!)
        #expect(csv == "date,workout,exercise,set,type,weight,unit,reps,rpe,note\n1970-01-01 00:00,Push,Bench,1,failure,135,lb,8,8,\"felt \"\"easy\"\", fast\"\n")
    }

    @Test func formatting() {
        #expect(Fmt.weight(135) == "135")
        #expect(Fmt.weight(137.5) == "137.5")
        #expect(Fmt.timer(125) == "2:05")
    }
}

@Suite struct MuscleTests {
    let now = Date(timeIntervalSince1970: 10_000_000)

    private func input(_ s: SetEntry, _ ex: Exercise, hoursAgo: Double, rpe: Int? = nil) -> MuscleSetInput {
        MuscleSetInput(set: s, exercise: ex, sessionDate: now.addingTimeInterval(-hoursAgo * 3600), sessionRPE: rpe)
    }

    @Test func sharesAndStimulus() {
        #expect(MuscleModel.shares(for: bench) == [.chest: 1, .triceps: 0.5, .shoulders: 0.5])
        #expect(MuscleModel.volumeShares(for: bench)[.chest] == 0.5)
        #expect(MuscleModel.stimulus(set(100, 5, type: .failure), sessionRPE: nil) == 1.25)
        #expect(MuscleModel.stimulus(set(100, 5, type: .warmup), sessionRPE: nil) == 0)
        #expect(MuscleModel.stimulus(set(100, 5), sessionRPE: 10) > 1.3)
    }

    @Test func freshnessDecaysOverTime() {
        // Three calibration sessions a week apart, 4 hard chest sets each, then one just now.
        var inputs: [MuscleSetInput] = []
        for (session, hours) in [(1, 22.0 * 24), (2, 15.0 * 24), (3, 8.0 * 24)] {
            for _ in 0..<4 { inputs.append(input(set(185, 6, session: Int64(session)), bench, hoursAgo: hours)) }
        }
        let rested = MuscleModel.statuses(inputs: inputs, unit: .lb, now: now)
        let chest = rested.first { $0.muscle == .chest }!
        #expect(chest.freshness == .recovered && !chest.calibrating)
        #expect(rested.first { $0.muscle == .quadriceps }!.freshness == .noData)

        for _ in 0..<4 { inputs.append(input(set(185, 6, session: 4), bench, hoursAgo: 1)) }
        let tired = MuscleModel.statuses(inputs: inputs, unit: .lb, now: now)
        #expect(tired.first { $0.muscle == .chest }!.freshness == .depleted)
        #expect(tired.first { $0.muscle == .triceps }!.freshness != .recovered)
        let later = MuscleModel.statuses(inputs: inputs, unit: .lb, now: now.addingTimeInterval(36 * 3600))
        #expect(later.first { $0.muscle == .chest }!.freshness == .fatigued)
        let muchLater = MuscleModel.statuses(inputs: inputs, unit: .lb, now: now.addingTimeInterval(96 * 3600))
        #expect(muchLater.first { $0.muscle == .chest }!.freshness == .recovered)
        #expect(tired.first { $0.muscle == .chest }!.weeklySets == 4)
    }

    @Test func strainAndRPE() {
        let sets = (0..<20).map { _ in set(100, 8) }
        #expect(MuscleModel.strain(sets: sets, rpe: nil) == 63)
        #expect(MuscleModel.strain(sets: [], rpe: 8) == 0)
        #expect(MuscleModel.estimatedRPE(sets: [set(100, 8), set(100, 8, type: .failure)]) == 8)
        #expect(MuscleModel.volumeByMuscle(sets: [set(100, 10, ex: "bench")], exercises: ["bench": bench], unit: .lb).first?.muscle == .chest)
    }
}

@Suite struct DatabaseTests {
    @Test func seedsLibraryWithDefaults() throws {
        let db = try AppDatabase.inMemory()
        let all = try db.exercisesByID()
        #expect(all.count == 887)
        #expect(all["Barbell_Bench_Press_-_Medium_Grip"]?.repTarget == 6)
        #expect(all["Dumbbell_Bench_Press"]?.countDouble == true)
        #expect(all["One_Arm_Dumbbell_Bench_Press"]?.countDouble == false)
        #expect(all["Pullups"]?.isBodyweight == true)
        let chestFly = try db.searchExercises(query: "chest fly").map(\.id)
        #expect(chestFly.contains("Dumbbell_Flyes") && chestFly.contains("Incline_Cable_Flye"))
    }

    @Test func migratesV1Data() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "seedExercises")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO workoutSession (id, dayName, startedAt, endedAt) VALUES (1, 'Push', '2026-12-01 10:00:00', '2026-12-01 11:00:00')")
            try db.execute(sql: "INSERT INTO sessionItem (id, sessionId, exerciseId, sortOrder, plannedSets) VALUES (1, 1, 'Pullups', 0, 3)")
            for (i, warm, amrap) in [(0, 1, 0), (1, 0, 0), (2, 0, 1)] {
                try db.execute(sql: """
                    INSERT INTO setEntry (sessionId, sessionItemId, exerciseId, setIndex, weight, unit, reps, isWarmup, isAMRAP, loggedAt)
                    VALUES (1, 1, 'Pullups', ?, 0, 'lb', 8, ?, ?, '2026-12-01 10:30:00')
                    """, arguments: [i, warm, amrap])
            }
        }
        let db = try AppDatabase(queue)
        let sets = try db.sessionRows(sessionId: 1)[0].sets
        #expect(sets.map(\.setType) == [.warmup, .working, .failure])
        #expect(sets.allSatisfy { $0.completed })
        #expect(try db.session(id: 1)?.rpe == nil)
    }

    @Test func workoutFlow() throws {
        let db = try AppDatabase.inMemory()
        let push = try db.addDay(name: "Push")
        try db.addTemplateItem(dayId: push.id!, exerciseId: "Barbell_Bench_Press_-_Medium_Grip", sets: 3)
        try db.addTemplateItem(dayId: push.id!, exerciseId: "Dumbbell_Bench_Press", sets: 2)

        // Session 1: planned rows are blank; completing one auto-fills the blanks after it.
        let s1 = try db.startSession(day: push, at: Date(timeIntervalSince1970: 1_000_000))
        var rows = try db.sessionRows(sessionId: s1.id!)
        #expect(rows.count == 2 && rows[0].sets.count == 3 && rows[1].sets.count == 2)
        #expect(rows[0].sets.allSatisfy { !$0.completed && $0.weight == 0 })
        // A warm-up completed first must not fill the blank working sets.
        var warm = rows[1].sets[0]
        warm.setType = .warmup
        warm.weight = 20
        warm.reps = 10
        try db.updateSet(warm)
        try db.completeSet(id: warm.id!)
        #expect(try db.sessionRows(sessionId: s1.id!)[1].sets[1].weight == 0)
        try db.uncompleteSet(id: warm.id!)
        warm.setType = .working
        warm.weight = 0
        warm.reps = 0
        try db.updateSet(warm)

        var first = rows[0].sets[0]
        first.weight = 185
        first.reps = 6
        try db.updateSet(first)
        try db.completeSet(id: first.id!)
        rows = try db.sessionRows(sessionId: s1.id!)
        #expect(rows[0].sets.map(\.weight) == [185, 185, 185])
        for s in rows[0].sets.dropFirst() { try db.completeSet(id: s.id!) }
        // A warm-up added and completed in session 1
        try db.addSet(sessionItemId: rows[0].item.id!)
        var extra = try db.sessionRows(sessionId: s1.id!)[0].sets.last!
        extra.setType = .warmup
        extra.weight = 95
        try db.updateSet(extra)
        try db.completeSet(id: extra.id!)
        #expect(try db.sessionDiffersFromTemplate(sessionId: s1.id!) == false) // warm-ups don't change the shape
        try db.finishSession(id: s1.id!, rpe: 8, at: Date(timeIntervalSince1970: 1_003_600))
        #expect(try db.openSession() == nil)
        // Never-completed dumbbell sets are dropped on finish
        #expect(try db.sessionRows(sessionId: s1.id!)[1].sets.isEmpty)
        let finished = try db.session(id: s1.id!)
        #expect(finished?.rpe == 8)

        // Session 2: prefilled from session 1 (warm-up first, then 3 working sets).
        let s2 = try db.startSession(day: push, at: Date(timeIntervalSince1970: 2_000_000))
        rows = try db.sessionRows(sessionId: s2.id!)
        #expect(rows[0].sets.map(\.setType) == [.warmup, .working, .working, .working])
        #expect(rows[0].sets.map(\.weight) == [95, 185, 185, 185])
        #expect(rows[0].sets.allSatisfy { !$0.completed })
        var heavy = rows[0].sets[1]
        heavy.weight = 195
        try db.updateSet(heavy)
        #expect(try db.completeSet(id: heavy.id!).contains(.heaviest))

        // Supersets: link bench with dumbbell press → shape differs; auto-save keeps link and skipped
        try db.linkSessionItemWithNext(id: rows[0].item.id!)
        rows = try db.sessionRows(sessionId: s2.id!)
        #expect(rows[0].item.supersetGroup != nil && rows[0].item.supersetGroup == rows[1].item.supersetGroup)
        try db.setSessionItemSkipped(id: rows[1].item.id!, skipped: true)
        #expect(try db.sessionDiffersFromTemplate(sessionId: s2.id!))
        // Swapping a slot with completed sets inserts a new slot after it
        try db.swapSessionItem(id: rows[0].item.id!, to: "Incline_Dumbbell_Press")
        rows = try db.sessionRows(sessionId: s2.id!)
        #expect(rows.map(\.exercise.id) == ["Barbell_Bench_Press_-_Medium_Grip", "Incline_Dumbbell_Press", "Dumbbell_Bench_Press"])
        try db.deleteSessionItem(id: rows[1].item.id!)
        try db.finishSession(id: s2.id!, rpe: 9, updateTemplate: true, at: Date(timeIntervalSince1970: 2_001_800))
        let template = try db.templateRows(dayId: push.id!)
        #expect(template.map(\.exercise.id) == ["Barbell_Bench_Press_-_Medium_Grip", "Dumbbell_Bench_Press"])
        #expect(template.map(\.item.sets) == [3, 2])
        #expect(template[0].item.supersetGroup != nil && template[0].item.supersetGroup == template[1].item.supersetGroup)

        // Stats only see completed hard sets
        let stats = try db.stats(from: nil, unit: .lb, now: Date(timeIntervalSince1970: 2_100_000))
        #expect(stats.workouts == 2)
        #expect(stats.sets == 4)
        #expect(stats.totalVolume == 185 * 6 * 3 + 195 * 6)
        let summaries = try db.sessionSummaries(unit: .lb)
        #expect((summaries.first?.strain ?? 0) > 0)
        let muscles = try db.muscleStatuses(unit: .lb, now: Date(timeIntervalSince1970: 2_002_000))
        #expect(muscles.first { $0.muscle == .chest }?.freshness != Freshness.noData)

        #expect(try db.exportRows().count == 5)
        try db.deleteSession(id: s2.id!)
        #expect(try db.stats(from: nil, unit: .lb).workouts == 1)
    }

    @Test func templateSupersetLinking() throws {
        let db = try AppDatabase.inMemory()
        let day = try db.addDay(name: "Pull")
        for ex in ["Pullups", "Barbell_Curl", "Hammer_Curls"] { try db.addTemplateItem(dayId: day.id!, exerciseId: ex) }
        var rows = try db.templateRows(dayId: day.id!)
        try db.linkTemplateItemWithNext(id: rows[0].item.id!)
        try db.linkTemplateItemWithNext(id: rows[1].item.id!)
        rows = try db.templateRows(dayId: day.id!)
        #expect(Set(rows.map(\.item.supersetGroup)).count == 1 && rows[0].item.supersetGroup != nil) // circuit of 3
        try db.unlinkTemplateItem(id: rows[2].item.id!)
        try db.unlinkTemplateItem(id: rows[1].item.id!)
        rows = try db.templateRows(dayId: day.id!)
        #expect(rows.allSatisfy { $0.item.supersetGroup == nil }) // lone member dissolved
    }

    @Test func unlinkFromNextSplitsCircuit() throws {
        let db = try AppDatabase.inMemory()
        let day = try db.addDay(name: "Arms")
        for ex in ["Pullups", "Barbell_Curl", "Hammer_Curls", "Dips_-_Triceps_Version"] { try db.addTemplateItem(dayId: day.id!, exerciseId: ex) }
        var rows = try db.templateRows(dayId: day.id!)
        for i in 0..<3 { try db.linkTemplateItemWithNext(id: rows[i].item.id!) }
        // A-B-C-D; split after A: A alone (dissolved), B-C-D stay a circuit.
        try db.unlinkTemplateItemFromNext(id: rows[0].item.id!)
        rows = try db.templateRows(dayId: day.id!)
        #expect(rows[0].item.supersetGroup == nil)
        #expect(rows[1].item.supersetGroup != nil && rows[1].item.supersetGroup == rows[3].item.supersetGroup)
        // Split after C: B-C pair, D alone.
        try db.unlinkTemplateItemFromNext(id: rows[2].item.id!)
        rows = try db.templateRows(dayId: day.id!)
        #expect(rows[1].item.supersetGroup != nil && rows[1].item.supersetGroup == rows[2].item.supersetGroup)
        #expect(rows[3].item.supersetGroup == nil)
    }

    @Test func deletingTemplateItemDissolvesPair() throws {
        let db = try AppDatabase.inMemory()
        let day = try db.addDay(name: "Pull")
        for ex in ["Pullups", "Barbell_Curl"] { try db.addTemplateItem(dayId: day.id!, exerciseId: ex) }
        var rows = try db.templateRows(dayId: day.id!)
        try db.linkTemplateItemWithNext(id: rows[0].item.id!)
        try db.deleteTemplateItem(id: rows[1].item.id!)
        rows = try db.templateRows(dayId: day.id!)
        #expect(rows.count == 1 && rows[0].item.supersetGroup == nil)
    }

    @Test func inputLimitsAndSafeFormatting() throws {
        #expect(Input.weight("137,5") == 137.5)
        #expect(Input.weight("inf") == nil && Input.weight("1e400") == nil && Input.weight("99999999999999999999") == nil)
        #expect(Input.reps("999999999999999999") == nil && Input.reps("8") == 8)
        #expect(Fmt.weight(.infinity) == "—" && Fmt.weight(1e20) == "—")

        let db = try AppDatabase.inMemory()
        let day = try db.addDay(name: "Push")
        try db.addTemplateItem(dayId: day.id!, exerciseId: "Pullups", sets: 1)
        let session = try db.startSession(day: day)
        var set = try db.sessionRows(sessionId: session.id!)[0].sets[0]
        set.weight = .infinity
        set.reps = Int.max
        try db.updateSet(set)
        let stored = try db.sessionRows(sessionId: session.id!)[0].sets[0]
        #expect(stored.weight == 0 && stored.reps == Input.maxReps)
    }

    @Test func editingSessionStartShiftsSetTimes() throws {
        let db = try AppDatabase.inMemory()
        let day = try db.addDay(name: "Push")
        try db.addTemplateItem(dayId: day.id!, exerciseId: "Pullups", sets: 1)
        let start = Date(timeIntervalSince1970: 1_000_000)
        var session = try db.startSession(day: day, at: start)
        var set = try db.sessionRows(sessionId: session.id!)[0].sets[0]
        set.weight = 0; set.reps = 8
        try db.updateSet(set)
        try db.completeSet(id: set.id!, at: start.addingTimeInterval(600))
        try db.finishSession(id: session.id!, rpe: 7, updateTemplate: false, at: start.addingTimeInterval(1800))
        session = try #require(try db.session(id: session.id!))
        session.startedAt = start.addingTimeInterval(-2 * 86_400)
        session.endedAt = session.startedAt.addingTimeInterval(1800)
        try db.updateSession(session)
        let moved = try db.sessionRows(sessionId: session.id!)[0].sets[0]
        #expect(moved.loggedAt == start.addingTimeInterval(600 - 2 * 86_400))
    }

    @Test func browsingShowsWholeLibrary() throws {
        let db = try AppDatabase.inMemory()
        #expect(try db.searchExercises(query: "").count > 800)
    }
}
