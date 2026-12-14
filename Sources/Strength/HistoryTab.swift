import Charts
import StrengthCore
import SwiftUI

enum StatsRange: String, CaseIterable, Identifiable {
    case all = "All time", year = "This year", month = "This month"
    var id: String { rawValue }
    var start: Date? {
        let cal = Calendar.current
        switch self {
        case .all: return nil
        case .year: return cal.dateInterval(of: .year, for: .now)?.start
        case .month: return cal.dateInterval(of: .month, for: .now)?.start
        }
    }
}

private struct DaySelection: Identifiable {
    let date: Date
    var id: Date { date }
}

struct HistoryTab: View {
    @Environment(AppModel.self) private var model
    @State private var volumes: [Date: Double] = [:]
    @State private var range: StatsRange = .all
    @State private var stats = StatsSummary()
    @State private var sessions: [SessionSummary] = []
    @State private var selectedDay: DaySelection?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HeatmapView(volumes: volumes, palette: model.palette) { day in
                        if volumes[day] != nil { selectedDay = DaySelection(date: day) }
                    }
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                } header: {
                    Text("Training days")
                } footer: {
                    Text("Darker = more total weight lifted that day, relative to your own history.")
                }
                .themedRow(model.palette)

                Section {
                    Picker("Range", selection: $range) {
                        ForEach(StatsRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    StatsGrid(stats: stats)
                    NavigationLink {
                        ExerciseVolumeList(items: stats.perExercise, rangeLabel: range.rawValue)
                    } label: {
                        Label("Volume by exercise", systemImage: "list.number")
                    }
                    NavigationLink {
                        ExerciseProgressList()
                    } label: {
                        Label("Progress charts", systemImage: "chart.xyaxis.line")
                    }
                    NavigationLink {
                        MuscleDetailView()
                    } label: {
                        Label { Text("Muscle load & freshness") } icon: { GlyphIcon(.muscleFreshness) }
                    }
                } header: {
                    Text("Stats")
                }
                .themedRow(model.palette)

                Section("Workouts") {
                    if loaded && sessions.isEmpty {
                        EmptyStateView(
                            illustration: "empty-no-workouts",
                            title: "No workouts yet",
                            message: "Finish a workout and it lands here, filling in your heatmap and stats.")
                    }
                    ForEach(sessions) { s in
                        NavigationLink(value: s.session.id!) {
                            SessionSummaryRow(summary: s)
                        }
                    }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle("History")
            .navigationDestination(for: Int64.self) { id in SessionDetail(sessionId: id) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton() } }
            .task(id: "\(model.revision)|\(range.rawValue)|\(model.unit.rawValue)") { load() }
            .sheet(item: $selectedDay) { sel in
                DaySessionsSheet(date: sel.date).appChrome(model)
            }
        }
    }

    private func load() {
        volumes = model.read { try model.db.dailyVolumes(unit: model.unit) } ?? [:]
        stats = model.read { try model.db.stats(from: range.start, unit: model.unit) } ?? StatsSummary()
        sessions = model.read { try model.db.sessionSummaries(unit: model.unit) } ?? []
        loaded = true
    }
}

// MARK: - Heatmap

struct HeatmapView: View {
    let volumes: [Date: Double]
    let palette: Palette
    let onTap: (Date) -> Void

    private let cell: CGFloat = 14
    private let gap: CGFloat = 3

    private var calendar: Calendar { Calendar.current }

    /// Week start dates from the earliest of (first workout, 52 weeks ago) through this week.
    private var weeks: [Date] {
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: .now)!.start
        let yearAgo = calendar.date(byAdding: .weekOfYear, value: -52, to: thisWeek)!
        let first = volumes.keys.min().map { calendar.dateInterval(of: .weekOfYear, for: $0)!.start } ?? yearAgo
        var cursor = min(first, yearAgo)
        var out: [Date] = []
        while cursor <= thisWeek {
            out.append(cursor)
            cursor = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor)!
        }
        return out
    }

    var body: some View {
        let thresholds = Calc.heatThresholds(Array(volumes.values))
        let today = calendar.startOfDay(for: .now)
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: gap) {
                    let allWeeks = weeks
                    ForEach(Array(allWeeks.enumerated()), id: \.element) { i, week in
                        VStack(spacing: gap) {
                            Text(monthLabel(for: week))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .frame(width: cell, height: 11, alignment: .leading)
                            ForEach(0..<7, id: \.self) { offset in
                                let day = calendar.date(byAdding: .day, value: offset, to: week)!
                                let level = Calc.heatLevel(volume: volumes[day], thresholds: thresholds)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(day > today ? Color.clear : palette.heatColor(level: level))
                                    .frame(width: cell, height: cell)
                                    .onTapGesture { onTap(day) }
                            }
                        }
                        // Visible (most recent) columns fill in left to right; older ones are already there.
                        .boardReveal(max(0, i - (allWeeks.count - 24)), step: 0.01)
                    }
                }
                .padding(.trailing, 2)
            }
            .defaultScrollAnchor(.trailing)

            HStack(spacing: 4) {
                Text("\(volumes.count) training days").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("Less").font(.caption2).foregroundStyle(.secondary)
                ForEach(0...5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(palette.heatColor(level: level))
                        .frame(width: 10, height: 10)
                }
                Text("More").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    /// Month abbreviation on the first week column of each month.
    private func monthLabel(for week: Date) -> String {
        let prev = calendar.date(byAdding: .weekOfYear, value: -1, to: week)!
        guard calendar.component(.month, from: week) != calendar.component(.month, from: prev) else { return "" }
        return week.formatted(.dateTime.month(.abbreviated))
    }
}

private struct DaySessionsSheet: View {
    let date: Date
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [SessionSummary] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(sessions) { s in
                    NavigationLink(value: s.session.id!) { SessionSummaryRow(summary: s) }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle(date.formatted(date: .abbreviated, time: .omitted))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Int64.self) { id in SessionDetail(sessionId: id) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: model.revision) {
                let all = model.read { try model.db.sessionSummaries(unit: model.unit) } ?? []
                sessions = all.filter { Calendar.current.isDate($0.session.startedAt, inSameDayAs: date) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Stats

private struct StatsGrid: View {
    @Environment(AppModel.self) private var model
    let stats: StatsSummary

    var body: some View {
        // Plain Grid, not LazyVGrid: lazy grids inside a List row can leave cells undrawn.
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                StatTile(value: Fmt.volume(stats.totalVolume), unit: model.unit.rawValue, label: "Total lifted").boardReveal(0)
                StatTile(value: "\(stats.workouts)", unit: nil, label: "Workouts").boardReveal(1)
            }
            GridRow {
                StatTile(value: "\(stats.sets)", unit: nil, label: "Working sets").boardReveal(2)
                StatTile(value: Fmt.volume(Double(stats.reps)), unit: nil, label: "Reps").boardReveal(3)
            }
            GridRow {
                StatTile(value: Fmt.duration(stats.duration), unit: nil, label: "Time trained").boardReveal(4)
                StatTile(value: "\(stats.currentWeekStreak)", unit: "wk", label: "Streak · best \(stats.longestWeekStreak)").boardReveal(5)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct StatTile: View {
    let value: String
    let unit: String?
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.board(.title)).lineLimit(1).minimumScaleFactor(0.6)
                if let unit { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
            BoardCaption(label).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ExerciseVolumeList: View {
    let items: [ExerciseVolume]
    let rangeLabel: String

    @Environment(AppModel.self) private var model
    @State private var sort = Sort.volume

    enum Sort: String, CaseIterable, Identifiable {
        case volume = "Volume", sets = "Sets", name = "Name"
        var id: String { rawValue }
    }

    private var sorted: [ExerciseVolume] {
        switch sort {
        case .volume: items.sorted { $0.volume > $1.volume }
        case .sets: items.sorted { $0.sets > $1.sets }
        case .name: items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Sort", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .themedRow(model.palette)
            Section(rangeLabel) {
                if items.isEmpty { Text("No sets logged yet.").foregroundStyle(.secondary) }
                ForEach(sorted) { item in
                    NavigationLink {
                        ExerciseDetail(exerciseId: item.exerciseId)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text("\(item.sets) sets").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(Fmt.volume(item.volume)) \(model.unit.rawValue)")
                                .font(.callout.monospacedDigit())
                        }
                    }
                }
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle("Volume by Exercise")
    }
}

private struct ExerciseProgressList: View {
    @Environment(AppModel.self) private var model
    @State private var exercises: [Exercise] = []

    var body: some View {
        List {
            if exercises.isEmpty { Text("Log some sets to see progress charts.").foregroundStyle(.secondary) }
            ForEach(exercises) { ex in
                NavigationLink(ex.name) { ExerciseDetail(exerciseId: ex.id) }
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle("Progress")
        .task(id: model.revision) {
            exercises = model.read { try model.db.loggedExercises() } ?? []
        }
    }
}

struct ExerciseDetail: View {
    let exerciseId: String

    @Environment(AppModel.self) private var model
    @State private var exercise: Exercise?
    @State private var points: [E1RMPoint] = []
    @State private var sets: [SetEntry] = []
    @State private var editing = false

    private var working: [SetEntry] { sets.filter(\.isHard) }

    var body: some View {
        List {
            Section("Estimated 1RM (\(model.unit.rawValue))") {
                if points.count < 2 {
                    Text(points.isEmpty ? "No working sets yet." : "Log this exercise in another workout to see a trend.")
                        .foregroundStyle(.secondary)
                }
                if !points.isEmpty {
                    Chart(points) { p in
                        LineMark(x: .value("Date", p.date), y: .value("e1RM", p.e1RM))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Date", p.date), y: .value("e1RM", p.e1RM))
                            .symbolSize(24)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 220)
                    .modifier(ChartDrawIn())
                    .padding(.vertical, 6)
                }
            }
            .themedRow(model.palette)

            Section("Records") {
                if let best = working.max(by: { e1RM($0) < e1RM($1) }) {
                    LabeledContent("Best e1RM", value: "\(Fmt.weight(e1RM(best).rounded())) \(model.unit.rawValue)")
                    LabeledContent("From", value: "\(model.formatSet(best)) on \(best.loggedAt.formatted(date: .abbreviated, time: .omitted))")
                }
                if let heaviest = working.max(by: { $0.weight(in: .lb) < $1.weight(in: .lb) }) {
                    LabeledContent("Heaviest", value: "\(model.formatSet(heaviest)) \(model.unit.rawValue)")
                }
                LabeledContent("Total volume", value: "\(Fmt.volume(working.reduce(0) { $0 + Calc.volume($1, exercise: exercise, in: model.unit) })) \(model.unit.rawValue)")
                LabeledContent("Working sets", value: "\(working.count)")
            }
            .themedRow(model.palette)

            Section("Best reps at each weight") {
                ForEach(repRecords) { r in
                    LabeledContent("\(Fmt.weight(r.weight)) \(model.unit.rawValue)", value: "\(r.reps) reps")
                }
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle(exercise?.name ?? "Exercise")
        .toolbar {
            if exercise != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Exercise settings")
                }
            }
        }
        .sheet(isPresented: $editing) {
            if let exercise { ExerciseSettingsView(exercise: exercise).appChrome(model) }
        }
        .task(id: "\(model.revision)|\(model.unit.rawValue)") {
            exercise = model.read { try model.db.exercise(id: exerciseId) } ?? nil
            points = model.read { try model.db.e1RMHistory(exerciseId: exerciseId, unit: model.unit) } ?? []
            sets = model.read { try model.db.sets(exerciseId: exerciseId) } ?? []
        }
    }

    private func e1RM(_ s: SetEntry) -> Double {
        Calc.e1RM(weight: s.weight(in: model.unit), reps: s.reps)
    }

    /// Rep PR table: best reps at each distinct weight (display unit, rounded to 0.25).
    private struct RepRecord: Identifiable {
        var weight: Double
        var reps: Int
        var id: Double { weight }
    }

    private var repRecords: [RepRecord] {
        var best: [Double: Int] = [:]
        for s in working {
            let w = (s.weight(in: model.unit) * 4).rounded() / 4
            best[w] = max(best[w] ?? 0, s.reps)
        }
        return best.sorted { $0.key > $1.key }.map { RepRecord(weight: $0.key, reps: $0.value) }
    }
}

// MARK: - Sessions

struct SessionSummaryRow: View {
    @Environment(AppModel.self) private var model
    let summary: SessionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(summary.session.dayName).font(.headline.width(.condensed)).textCase(.uppercase).tracking(0.5)
                Spacer()
                Text(summary.session.startedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("\(summary.workingSets) sets · \(Fmt.volume(summary.volume)) \(model.unit.rawValue) · strain \(summary.strain)" +
                 (summary.session.duration.map { " · \(Fmt.duration($0))" } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct SessionDetail: View {
    let sessionId: Int64

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var session: WorkoutSession?
    @State private var rows: [SessionRow] = []
    @State private var editingSet: SetEntry?
    @State private var confirmDelete = false
    @State private var editingTimes = false

    var body: some View {
        List {
            if let session {
                Section {
                    LabeledContent("Date", value: session.startedAt.formatted(date: .complete, time: .shortened))
                    if let d = session.duration { LabeledContent("Duration", value: Fmt.duration(d)) }
                    if let rpe = session.rpe { LabeledContent("Effort (RPE)", value: "\(rpe) / 10") }
                    LabeledContent {
                        Text("\(MuscleModel.strain(sets: rows.flatMap(\.sets), rpe: session.rpe)) / 100").monospacedDigit()
                    } label: {
                        Label { Text("Strain") } icon: { GlyphIcon(.strainGauge).foregroundStyle(.tint) }
                    }
                    LabeledContent("Volume", value: "\(Fmt.volume(volume)) \(model.unit.rawValue)")
                    Button("Edit times") { editingTimes = true }
                }
                .themedRow(model.palette)
            }

            ForEach(rows.filter { !$0.sets.isEmpty }) { row in
                Section(row.exercise.name) {
                    ForEach(row.sets) { set in
                        Button { editingSet = set } label: {
                            HStack {
                                Text(set.setType.badge ?? "\(row.sets.filter { $0.setType == .working && $0.setIndex <= set.setIndex }.count)")
                                    .font(.caption.bold())
                                    .frame(width: 22)
                                    .foregroundStyle(.secondary)
                                Text("\(model.format(set.weight, from: set.unit)) \(model.unit.rawValue) × \(set.reps)")
                                    .monospacedDigit()
                                if set.setType != .working { Text(set.setType.label).font(.caption2.bold()).foregroundStyle(.orange) }
                                Spacer()
                                if let note = set.note {
                                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { row.sets[$0].id }
                        model.perform { for id in ids { try model.db.deleteSet(id: id) } }
                    }
                }
                .themedRow(model.palette)
            }

            Section {
                Button("Delete workout", role: .destructive) { confirmDelete = true }
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle(session?.dayName ?? "Workout")
        .task(id: model.revision) {
            session = model.read { try model.db.session(id: sessionId) } ?? nil
            rows = model.read { try model.db.sessionRows(sessionId: sessionId) } ?? []
        }
        .sheet(item: $editingSet) { set in SetEditor(set: set).appChrome(model) }
        .sheet(isPresented: $editingTimes) {
            if let session { SessionTimesEditor(session: session).appChrome(model) }
        }
        .confirmationDialog("Delete this workout and all its sets?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.perform { try model.db.deleteSession(id: sessionId) }
                dismiss()
            }
        }
    }

    private var volume: Double {
        rows.reduce(0) { total, row in
            total + row.sets.reduce(0) { $0 + Calc.volume($1, exercise: row.exercise, in: model.unit) }
        }
    }
}

private struct SessionTimesEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var session: WorkoutSession
    @State private var end = Date.now

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Started", selection: $session.startedAt)
                DatePicker("Ended", selection: $end, in: session.startedAt...)
            }
            .themedList(model.palette)
            .navigationTitle("Workout Times")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        session.endedAt = max(end, session.startedAt)
                        model.perform { try model.db.updateSession(session) }
                        dismiss()
                    }
                }
            }
            .onAppear { end = session.endedAt ?? .now }
        }
    }
}


/// Draws a chart in from left to right once, like a line being plotted. Reduce Motion: fade.
struct ChartDrawIn: ViewModifier {
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.revealEpoch) private var epoch

    func body(content: Content) -> some View {
        content
            .mask(alignment: .leading) {
                GeometryReader { geo in
                    Rectangle().frame(width: reduceMotion ? geo.size.width : geo.size.width * progress)
                }
            }
            .opacity(reduceMotion ? progress : 1)
            .onAppear(perform: play)
            .onChange(of: epoch) { replay(hide: { progress = 0 }, show: play) }
    }

    private func play() {
        withAnimation(.easeOut(duration: reduceMotion ? 0.2 : 0.8).delay(0.1)) { progress = 1 }
    }
}
