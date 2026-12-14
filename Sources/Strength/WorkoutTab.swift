import StrengthCore
import SwiftUI

struct WorkoutTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let id = model.activeSessionId {
            SessionView(sessionId: id)
                .id(id)
        } else {
            DayPickerView()
        }
    }
}

// MARK: - Day picker

struct DayPickerView: View {
    @Environment(AppModel.self) private var model
    @State private var loaded = false
    @State private var days: [DaySummary] = []
    @State private var open: WorkoutSession?
    @State private var muscles: [MuscleStatus] = []
    @State private var confirmDiscard = false
    @State private var blockedStart = false

    private var suggestedDayId: Int64? {
        let candidates = days.filter { $0.exerciseCount > 0 }
        guard candidates.count >= 2 else { return nil }
        return candidates.min { ($0.lastDone ?? .distantPast) < ($1.lastDone ?? .distantPast) }?.day.id
    }

    var body: some View {
        NavigationStack {
            List {
                if let open {
                    Section("Unfinished workout") {
                        Button {
                            model.activeSessionId = open.id
                        } label: {
                            HStack {
                                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint)
                                VStack(alignment: .leading) {
                                    Text("Resume \(open.dayName)").font(.headline)
                                    Text("Started \(open.startedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                        Button("Discard workout", role: .destructive) { confirmDiscard = true }
                    }
                    .themedRow(model.palette)
                }

                Section {
                    ForEach(days) { summary in
                        Button { start(summary.day) } label: {
                            DayRow(summary: summary, suggested: summary.day.id == suggestedDayId)
                        }
                        .foregroundStyle(.primary)
                    }
                    Button { start(nil) } label: {
                        Label("Empty workout", systemImage: "plus")
                    }
                } header: {
                    Text("Start a workout")
                } footer: {
                    if loaded && days.isEmpty {
                        Text("Create your days (e.g. Push, Pull, Legs) in the Templates tab.")
                    }
                }
                .themedRow(model.palette)

                Section {
                    NavigationLink {
                        MuscleDetailView()
                    } label: {
                        FreshnessCard(statuses: muscles)
                    }
                } header: {
                    Label { Text("Muscle freshness") } icon: { GlyphIcon(.muscleFreshness, size: 15) }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle("Workout")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton() } }
            .task(id: model.revision) {
                days = model.read { try model.db.daySummaries() } ?? []
                loaded = true
                open = model.read { try model.db.openSession() } ?? nil
                muscles = model.read { try model.db.muscleStatuses(unit: model.unit) } ?? []
            }
            .confirmationDialog("Discard this workout? Logged sets will be deleted.", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    if let id = open?.id {
                        model.stopRest()
                        model.perform { try model.db.deleteSession(id: id) }
                    }
                }
            }
            .alert("Finish or discard your unfinished workout first.", isPresented: $blockedStart) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func start(_ day: Day?) {
        guard open == nil else { blockedStart = true; return }
        if let session = model.perform({ try model.db.startSession(day: day, unit: model.unit) }) {
            model.requestNotificationPermission()
            model.activeSessionId = session.id
        }
    }
}

private struct DayRow: View {
    let summary: DaySummary
    let suggested: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(summary.day.name).font(.headline)
                    if suggested {
                        Text("Longest ago")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.tint.opacity(0.18), in: Capsule())
                            .foregroundStyle(.tint)
                    }
                }
                Text("\(summary.exerciseCount) exercise\(summary.exerciseCount == 1 ? "" : "s") · \(lastDoneText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private var lastDoneText: String {
        guard let last = summary.lastDone else { return "never done" }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: last), to: cal.startOfDay(for: .now)).day ?? 0
        switch days {
        case ..<1: return "last done today"
        case 1: return "last done yesterday"
        default: return "last done \(days) days ago"
        }
    }
}

// MARK: - Active session

private enum SessionSheet: Identifiable {
    case add
    case swap(itemId: Int64)
    case settings(Exercise)
    case editSet(SetEntry)
    case finish

    var id: String {
        switch self {
        case .add: "add"
        case .swap(let id): "swap-\(id)"
        case .settings(let ex): "settings-\(ex.id)"
        case .editSet(let s): "set-\(s.id ?? -1)"
        case .finish: "finish"
        }
    }
}

/// Working sets are numbered 1, 2, …; other types show their letter (W, F, D, C).
func setLabel(_ set: SetEntry, in sets: [SetEntry]) -> String {
    if let badge = set.setType.badge { return badge }
    return String(sets.filter { $0.setType == .working && $0.setIndex <= set.setIndex }.count)
}

/// Superset letters (A, B, …) in order of first appearance.
func supersetLetters(_ groups: [Int?]) -> [Int: String] {
    var out: [Int: String] = [:]
    for g in groups.compactMap({ $0 }) where out[g] == nil {
        let scalar = UnicodeScalar(65 + out.count % 26)!
        out[g] = String(Character(scalar))
    }
    return out
}

struct SessionView: View {
    let sessionId: Int64

    @Environment(AppModel.self) private var model
    @State private var session: WorkoutSession?
    @State private var rows: [SessionRow] = []
    @State private var lastTime: [String: [SetEntry]] = [:]
    @State private var sheet: SessionSheet?
    @State private var confirmDiscard = false
    @State private var prBanner: String?
    @State private var reordering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var letters: [Int: String] { supersetLetters(rows.map(\.item.supersetGroup)) }
    private var completedCount: Int { rows.flatMap(\.sets).filter(\.completed).count }
    private var totalCount: Int { rows.filter { !$0.item.skipped }.flatMap(\.sets).count }
    private var sessionVolume: Double {
        rows.reduce(0) { acc, row in
            acc + row.sets.filter(\.completed).reduce(0) { $0 + Calc.volume($1, exercise: row.exercise, in: model.unit) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if reordering { reorderList } else { sessionList }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if reordering {
                        EmptyView()
                    } else {
                        Menu {
                            Button { reordering = true } label: { Label("Reorder exercises", systemImage: "arrow.up.arrow.down") }
                            Button { model.activeSessionId = nil } label: { Label("Back to days", systemImage: "chevron.left") }
                            Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard workout", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(reordering ? "Reorder" : (session?.dayName ?? "Workout")).font(.headline)
                        if let start = session?.startedAt, !reordering {
                            Text(start, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if reordering {
                        Button("Done") { reordering = false }.bold()
                    } else {
                        Button("Finish") {
                            hideKeyboard()
                            sheet = .finish
                        }
                        .bold()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                }
            }
            .safeAreaInset(edge: .bottom) { RestTimerBar() }
            .overlay(alignment: .top) {
                if let prBanner {
                    GoodLiftBanner(text: prBanner)
                        .id(prBanner)
                        .padding(.top, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.9, anchor: .top)))
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.3), value: prBanner)
            .sensoryFeedback(.success, trigger: prBanner) { _, new in new != nil }
            .animation(.default, value: reordering)
            .task(id: model.revision) { load() }
            .sheet(item: $sheet) { sheet in
                sheetContent(sheet).appChrome(model)
            }
            .confirmationDialog("Discard this workout? Logged sets will be deleted.", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    model.stopRest()
                    model.perform { try model.db.deleteSession(id: sessionId) }
                    model.activeSessionId = nil
                }
            }
        }
    }

    /// Compact list of exercises with drag handles.
    private var reorderList: some View {
        List {
            Section {
                ForEach(rows) { row in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.exercise.name).font(.body)
                            let done = row.sets.filter(\.completed).count
                            Text(row.item.skipped ? "Skipped" : "\(done)/\(row.sets.count) sets done")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let g = row.item.supersetGroup, let letter = letters[g] {
                            Text(letter)
                                .font(.caption.bold())
                                .frame(width: 22, height: 22)
                                .background(.tint.opacity(0.18), in: Circle())
                                .foregroundStyle(.tint)
                        }
                    }
                }
                .onMove { from, to in
                    rows.move(fromOffsets: from, toOffset: to)
                    let ids = rows.compactMap(\.item.id)
                    model.perform { try model.db.reorderSessionItems(ids) }
                }
            } footer: {
                Text("Drag the handles to change the order. Supersets keep their letter; drag linked exercises next to each other to keep them together.")
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .environment(\.editMode, .constant(.active))
    }

    private var sessionList: some View {
            List {
                if totalCount > 0 {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(completedCount)")
                                    .font(.board(.title))
                                    .contentTransition(.numericText(value: Double(completedCount)))
                                Text("/ \(totalCount)").font(.board(.title3, weight: .semibold)).foregroundStyle(.secondary)
                                BoardCaption("sets")
                                Spacer()
                                BoardCaption("\(Fmt.volume(sessionVolume)) \(model.unit.rawValue)")
                                    .contentTransition(.numericText(value: sessionVolume))
                            }
                            ProgressView(value: Double(completedCount), total: Double(totalCount))
                                .tint(completedCount == totalCount ? .green : model.palette.accent)
                        }
                        .animation(.snappy, value: completedCount)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(completedCount) of \(totalCount) sets done")
                    }
                    .themedRow(model.palette)
                }

                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Section {
                        if row.item.skipped {
                            Button("Skipped — tap to restore") {
                                model.perform { try model.db.setSessionItemSkipped(id: row.item.id!, skipped: false) }
                            }
                            .font(.callout)
                        } else {
                            exerciseContent(row, index: index)
                        }
                    } header: {
                        exerciseHeader(row, index: index)
                    }
                    .listRowBackground(supersetBackground(row))
                }

                Section {
                    Button { sheet = .add } label: { Label("Add exercise", systemImage: "plus") }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .listSectionSpacing(.compact)
            .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Pieces

    private func supersetBackground(_ row: SessionRow) -> Color? {
        guard row.item.supersetGroup != nil else { return model.palette.card }
        return model.palette.accent.opacity(0.07)
    }

    private func isLinkedToNext(_ index: Int) -> Bool {
        guard index + 1 < rows.count, let g = rows[index].item.supersetGroup else { return false }
        return rows[index + 1].item.supersetGroup == g
    }

    private func exerciseHeader(_ row: SessionRow, index: Int) -> some View {
        HStack(spacing: 8) {
            if let g = row.item.supersetGroup, let letter = letters[g] {
                let size = rows.filter { $0.item.supersetGroup == g }.count
                Label { Text("\(size >= 3 ? "Circuit" : "Superset") \(letter)") } icon: { GlyphIcon(.supersetLink, size: 12) }
                    .labelStyle(.titleAndIcon)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.tint.opacity(0.18), in: Capsule())
                    .foregroundStyle(.tint)
            }
            Text(row.exercise.name)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .textCase(nil)
                .lineLimit(2)
            Spacer()
            Menu {
                Button { sheet = .swap(itemId: row.item.id!) } label: {
                    Label(row.sets.contains(where: \.completed) ? "Switch to another exercise" : "Replace exercise", systemImage: "arrow.left.arrow.right")
                }
                if index + 1 < rows.count {
                    if isLinkedToNext(index) {
                        Button {
                            model.perform { try model.db.unlinkSessionItemFromNext(id: row.item.id!) }
                        } label: { Label("Unlink from next", systemImage: "link.badge.plus") }
                    } else {
                        Button {
                            model.perform { try model.db.linkSessionItemWithNext(id: row.item.id!) }
                        } label: { Label { Text("Superset with next") } icon: { AppAsset.icon("superset") } }
                    }
                }
                if row.item.supersetGroup != nil {
                    Button {
                        model.perform { try model.db.unlinkSessionItem(id: row.item.id!) }
                    } label: { Label("Remove from superset", systemImage: "xmark.circle") }
                }
                Button { reordering = true } label: { Label("Reorder exercises", systemImage: "arrow.up.arrow.down") }
                Button { sheet = .settings(row.exercise) } label: { Label("Exercise settings", systemImage: "slider.horizontal.3") }
                Button {
                    model.perform { try model.db.setSessionItemSkipped(id: row.item.id!, skipped: true) }
                } label: { Label("Skip", systemImage: "forward") }
                Button(role: .destructive) {
                    model.perform { try model.db.deleteSessionItem(id: row.item.id!) }
                } label: { Label("Remove exercise", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
            }
        }
    }

    @ViewBuilder
    private func exerciseContent(_ row: SessionRow, index: Int) -> some View {
        let previous = lastTime[row.exercise.id] ?? []

        HStack(spacing: 10) {
            if let hint = Calc.suggestion(lastWorking: previous, exercise: row.exercise) {
                Label(
                    hint.increased
                        ? "Hit \(row.exercise.repTarget) reps last time — try \(model.format(hint.weight, from: hint.unit, withUnit: true))"
                        : "Aim for \(row.exercise.repTarget) reps at \(model.format(hint.weight, from: hint.unit, withUnit: true))",
                    systemImage: hint.increased ? "arrow.up.circle.fill" : "target")
                    .font(.caption)
                    .foregroundStyle(hint.increased ? Color.green : Color.secondary)
            } else {
                Text("First time — enter your sets").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { sheet = .settings(row.exercise) } label: {
                Label(Fmt.timer(row.exercise.restSeconds), systemImage: "timer")
                    .font(.caption.monospacedDigit())
            }
            .buttonStyle(.borderless)
        }

        SetTableHeader(unit: model.unit)

        ForEach(row.sets) { set in
            SetRowView(
                set: set,
                label: label(for: set, in: row.sets),
                previous: previousSet(for: set, in: row.sets, previous: previous),
                barbell: row.exercise.equipment?.lowercased() == "barbell",
                onComplete: { saved, prs in handleCompleted(saved, prs, row: row, index: index) },
                onEditDetails: { sheet = .editSet($0) },
                rowBackground: supersetBackground(row)
            )
            .id(set.id)
        }
        .onDelete { offsets in
            let ids = offsets.compactMap { row.sets[$0].id }
            model.perform { for id in ids { try model.db.deleteSet(id: id) } }
        }

        Button {
            model.perform { try model.db.addSet(sessionItemId: row.item.id!, unit: model.unit) }
        } label: {
            Label("Add set", systemImage: "plus")
                .font(.callout)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderless)

        if isLinkedToNext(index) {
            Label("Then \(rows[index + 1].exercise.name)", systemImage: "arrow.down")
                .font(.caption)
                .foregroundStyle(.tint)
        }
    }

    /// Working sets are numbered; other types show their letter.
    private func label(for set: SetEntry, in sets: [SetEntry]) -> String { setLabel(set, in: sets) }

    /// Last time's matching set: warm-ups line up with warm-ups, everything else by position.
    private func previousSet(for set: SetEntry, in sets: [SetEntry], previous: [SetEntry]) -> SetEntry? {
        let isWarm = set.setType == .warmup
        let position = sets.filter { ($0.setType == .warmup) == isWarm && $0.setIndex < set.setIndex }.count
        let candidates = previous.filter { ($0.setType == .warmup) == isWarm }
        return position < candidates.count ? candidates[position] : nil
    }

    private func handleCompleted(_ set: SetEntry, _ prs: PRFlags, row: SessionRow, index: Int) {
        if set.isHard, !prs.isEmpty {
            prBanner = prs.labels.joined(separator: " · ")
            Task {
                try? await Task.sleep(for: .seconds(3))
                prBanner = nil
            }
        }
        // Within a superset, rest only after the last exercise in the group.
        if isLinkedToNext(index) {
            model.stopRest()
            return
        }
        model.startRest(seconds: set.isWarmup ? min(60, row.exercise.restSeconds) : row.exercise.restSeconds)
    }

    @ViewBuilder
    private func sheetContent(_ sheet: SessionSheet) -> some View {
        switch sheet {
        case .add:
            ExercisePicker(title: "Add Exercise") { ex in
                model.perform { try model.db.addSessionItem(sessionId: sessionId, exerciseId: ex.id, unit: model.unit) }
            }
        case .swap(let itemId):
            ExercisePicker(title: "Replace Exercise") { ex in
                model.perform { try model.db.swapSessionItem(id: itemId, to: ex.id, unit: model.unit) }
            }
        case .settings(let ex):
            ExerciseSettingsView(exercise: ex)
        case .editSet(let set):
            SetEditor(set: set)
        case .finish:
            FinishWorkoutSheet(sessionId: sessionId)
        }
    }

    private func load() {
        session = model.read { try model.db.session(id: sessionId) } ?? nil
        guard let session, session.endedAt == nil else {
            model.activeSessionId = nil
            return
        }
        rows = model.read { try model.db.sessionRows(sessionId: sessionId) } ?? []
        var last: [String: [SetEntry]] = [:]
        for row in rows where last[row.exercise.id] == nil {
            last[row.exercise.id] = model.read {
                try model.db.lastPerformance(exerciseId: row.exercise.id, excludingSession: sessionId)
            } ?? []
        }
        lastTime = last
    }
}

private struct SetTableHeader: View {
    let unit: WeightUnit
    var body: some View {
        HStack(spacing: 8) {
            BoardCaption("Set").frame(width: 34)
            BoardCaption("Previous").frame(maxWidth: .infinity, alignment: .leading)
            BoardCaption(unit.rawValue).frame(width: 76)
            BoardCaption("Reps").frame(width: 52)
            BoardCaption("Lift").frame(width: 44)
        }
    }
}

/// One row of the set table. Typing saves quietly; ticking completes the set.
private struct SetRowView: View {
    @Environment(AppModel.self) private var model
    let set: SetEntry
    let label: String
    let previous: SetEntry?
    var barbell = false
    let onComplete: (SetEntry, PRFlags) -> Void
    /// Receives the set with the values currently typed in the row.
    let onEditDetails: (SetEntry) -> Void
    var rowBackground: Color? = nil

    @State private var weightText = ""
    @State private var repsText = ""
    @State private var lastWritten: SetEntry?
    @FocusState private var focus: Field?
    private enum Field { case weight, reps }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Set type", selection: Binding(
                    get: { set.setType },
                    set: { type in
                        var s = current
                        s.setType = type
                        model.perform { try model.db.updateSet(s) }
                    }
                )) {
                    ForEach(SetType.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Button { onEditDetails(current) } label: { Label(set.note == nil ? "Add note" : "Edit note", systemImage: "note.text") }
            } label: {
                if let art = set.setType.badgeArtwork {
                    art.resizable()
                        .frame(width: 30, height: 30)
                        .frame(width: 34, height: 30)
                        .accessibilityLabel(set.setType.label)
                } else {
                    Text(label)
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(typeColor)
                        .frame(width: 34, height: 30)
                        .background(typeColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                }
            }
            .buttonStyle(.borderless)

            Button {
                guard let previous else { return }
                weightText = model.format(previous.weight, from: previous.unit)
                repsText = String(previous.reps)
                save()
            } label: {
                HStack(spacing: 3) {
                    Text(previous.map { "\(model.format($0.weight, from: $0.unit))×\($0.reps)" } ?? "—")
                    if set.note != nil { Image(systemName: "note.text").font(.caption2) }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)

            TextField(placeholderWeight, text: $weightText)
                .keyboardType(.decimalPad)
                .focused($focus, equals: .weight)
                .multilineTextAlignment(.center)
                .font(.board(.title3))
                .frame(width: 76, height: 34)
                .background(.quaternary.opacity(set.completed ? 0 : 0.6), in: RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .leading) {
                    if barbell { PlateTick(color: PlateColor.color(weight: current.weight, unit: model.unit)).padding(.leading, 4) }
                }
                .onChange(of: weightText) { old, new in
                    // Refuse keystrokes that make an invalid or out-of-range number.
                    if !new.isEmpty, new != ".", new != ",", Input.weight(new) == nil { weightText = old; return }
                    save()
                }

            TextField(previous.map { String($0.reps) } ?? "0", text: $repsText)
                .keyboardType(.numberPad)
                .focused($focus, equals: .reps)
                .multilineTextAlignment(.center)
                .font(.board(.title3))
                .frame(width: 52, height: 34)
                .background(.quaternary.opacity(set.completed ? 0 : 0.6), in: RoundedRectangle(cornerRadius: 7))
                .onChange(of: repsText) { old, new in
                    if !new.isEmpty, Input.reps(new) == nil { repsText = old; return }
                    save()
                }

            Button(action: toggleComplete) {
                JudgeLights(lit: set.completed, size: 6)
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.9), trigger: set.completed) { _, new in new }
            .disabled(!set.completed && (Int(repsText) ?? 0) <= 0)
            .accessibilityLabel(set.completed ? "Mark set not done" : "Complete set")
        }
        .listRowBackground(
            ZStack {
                rowBackground ?? model.palette.card ?? Color(.secondarySystemGroupedBackground)
                Color.green.opacity(set.completed ? 0.10 : 0)
            }
            .animation(.easeOut(duration: 0.25), value: set.completed)
        )
        .onAppear(perform: syncFromSet)
        .onChange(of: set) {
            lastWritten = nil   // a reload means `set` matches the database again
            syncFromSet()
        }
    }

    private var typeColor: Color {
        switch set.setType {
        case .warmup: .orange
        case .working: .primary
        case .failure: .red
        case .drop: .purple
        case .cooldown: .teal
        }
    }

    private var placeholderWeight: String {
        previous.map { model.format($0.weight, from: $0.unit) } ?? "0"
    }

    /// The set with the text fields applied, in the display unit.
    private var current: SetEntry {
        var s = set
        if let w = Input.weight(weightText) {
            s.weight = w
            s.unit = model.unit
        } else if weightText.isEmpty {
            s.weight = 0
            s.unit = model.unit
        }
        s.reps = Input.reps(repsText) ?? (repsText.isEmpty ? 0 : s.reps)
        return s
    }

    private func syncFromSet() {
        guard focus == nil else { return }
        let blank = !set.completed && set.weight == 0 && set.reps == 0
        weightText = blank ? "" : model.format(set.weight, from: set.unit)
        repsText = blank || set.reps == 0 ? "" : String(set.reps)
    }

    private func save() {
        let s = current
        // Quiet saves don't reload `set`, so compare against what was last written.
        let stored = lastWritten ?? set
        guard s.weight != stored.weight || s.reps != stored.reps || s.unit != stored.unit else { return }
        model.performQuietly { try model.db.updateSet(s) }
        lastWritten = s
    }

    private func toggleComplete() {
        focus = nil
        guard let id = set.id else { return }
        if set.completed {
            model.perform { try model.db.uncompleteSet(id: id) }
            return
        }
        let s = current
        if let prs = model.perform({ () throws -> PRFlags in
            try model.db.updateSet(s)
            return try model.db.completeSet(id: id)
        }) {
            var done = s
            done.completed = true
            onComplete(done, prs)
        }
    }
}

// MARK: - Finish

struct FinishWorkoutSheet: View {
    let sessionId: Int64

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var session: WorkoutSession?
    @State private var rows: [SessionRow] = []
    @State private var prs: [(name: String, flags: PRFlags)] = []
    @State private var rpe: Double = 7
    @State private var differs = false
    @State private var updateTemplate = false

    private var doneSets: [SetEntry] { rows.flatMap(\.sets).filter(\.completed) }
    private var unfinished: Int { rows.filter { !$0.item.skipped }.flatMap(\.sets).filter { !$0.completed }.count }
    private var exercises: [String: Exercise] { Dictionary(rows.map { ($0.exercise.id, $0.exercise) }, uniquingKeysWith: { a, _ in a }) }
    private var volume: Double { doneSets.reduce(0) { $0 + Calc.volume($1, exercise: exercises[$1.exerciseId], in: model.unit) } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AttemptCardHeader(
                        dayName: session?.dayName ?? "Workout",
                        date: session?.startedAt ?? .now,
                        duration: Date.now.timeIntervalSince(session?.startedAt ?? .now),
                        volume: volume,
                        unit: model.unit,
                        workingSets: doneSets.filter(\.isHard).count,
                        warmups: doneSets.filter(\.isWarmup).count,
                        strain: MuscleModel.strain(sets: doneSets, rpe: Int(rpe)))
                }
                .themedRow(model.palette)

                let attempts = rows.filter { $0.sets.contains(where: \.isHard) }
                if !attempts.isEmpty {
                    Section {
                        ForEach(Array(attempts.enumerated()), id: \.element.id) { i, row in
                            AttemptRow(
                                name: row.exercise.name,
                                sets: row.sets.filter(\.isHard),
                                isPR: prs.contains { $0.name == row.exercise.name })
                                .boardReveal(i, step: 0.08)
                        }
                    } header: {
                        BoardCaption("Attempts")
                    }
                    .themedRow(model.palette)
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Effort (RPE)")
                            Spacer()
                            Text("\(Int(rpe)) · \(rpeLabel)").bold().monospacedDigit()
                        }
                        Slider(value: $rpe, in: 1...10, step: 1)
                    }
                } footer: {
                    Text("Pre-set from your sets (failure sets push it up). Adjust to how hard the whole workout felt; it scales strain and muscle fatigue.")
                }
                .themedRow(model.palette)

                if !prs.isEmpty {
                    Section("Personal records") {
                        ForEach(prs, id: \.name) { pr in
                            Label {
                                VStack(alignment: .leading) {
                                    Text(pr.name)
                                    Text(pr.flags.labels.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                GlyphIcon(.prMedal).foregroundStyle(.yellow)
                            }
                        }
                    }
                    .themedRow(model.palette)
                }

                let byMuscle = MuscleModel.volumeByMuscle(sets: doneSets, exercises: exercises, unit: model.unit)
                if !byMuscle.isEmpty {
                    Section("Weight lifted by muscle") {
                        let top = byMuscle.first?.volume ?? 1
                        ForEach(byMuscle) { mv in
                            HStack {
                                Text(mv.muscle.label).frame(width: 110, alignment: .leading)
                                ProgressView(value: mv.volume, total: top).tint(model.palette.heat)
                                Text(Fmt.volume(mv.volume)).font(.caption.monospacedDigit()).frame(width: 64, alignment: .trailing)
                            }
                        }
                    }
                    .themedRow(model.palette)
                }

                if session?.dayId != nil {
                    Section {
                        if model.autoUpdateTemplate {
                            Label(differs ? "\(session?.dayName ?? "") template will be updated" : "Template unchanged",
                                  systemImage: "arrow.triangle.2.circlepath")
                        } else if differs {
                            Toggle("Update \(session?.dayName ?? "") template", isOn: $updateTemplate)
                        } else {
                            Label("Matches the template", systemImage: "checkmark.circle")
                        }
                    } footer: {
                        Text("Saves exercises, order, set counts and supersets. Turn on auto-update in Settings to always save.")
                    }
                    .themedRow(model.palette)
                }

                Section {
                    if doneSets.isEmpty {
                        Button("Discard empty workout", role: .destructive) {
                            model.stopRest()
                            model.perform { try model.db.deleteSession(id: sessionId) }
                            model.activeSessionId = nil
                            dismiss()
                        }
                    } else {
                        Button {
                            finish()
                        } label: {
                            Text("Save workout").bold().frame(maxWidth: .infinity)
                        }
                    }
                } footer: {
                    if unfinished > 0 && !doneSets.isEmpty {
                        Text("\(unfinished) unticked set\(unfinished == 1 ? "" : "s") will be discarded.")
                    }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle("Finish Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Keep going") { dismiss() } }
            }
            .task { load() }
        }
    }

    private var rpeLabel: String {
        switch Int(rpe) {
        case ...4: "Easy"
        case 5...6: "Moderate"
        case 7: "Hard"
        case 8: "Very hard"
        case 9: "Near max"
        default: "Max effort"
        }
    }

    private func load() {
        session = model.read { try model.db.session(id: sessionId) } ?? nil
        rows = model.read { try model.db.sessionRows(sessionId: sessionId) } ?? []
        rpe = Double(MuscleModel.estimatedRPE(sets: doneSets))
        differs = model.read { try model.db.sessionDiffersFromTemplate(sessionId: sessionId) } ?? false
        var found: [(String, PRFlags)] = []
        for row in rows {
            let prior = (model.read { try model.db.sets(exerciseId: row.exercise.id) } ?? []).filter { $0.sessionId != sessionId }
            let flags = row.sets.filter(\.isHard).reduce(into: PRFlags()) { $0.formUnion(Calc.prs(for: $1, prior: prior)) }
            if !flags.isEmpty { found.append((row.exercise.name, flags)) }
        }
        prs = found.map { (name: $0.0, flags: $0.1) }
    }

    private func finish() {
        model.stopRest()
        let save = model.autoUpdateTemplate || updateTemplate
        model.perform { try model.db.finishSession(id: sessionId, rpe: Int(rpe), updateTemplate: save && differs) }
        model.activeSessionId = nil
        dismiss()
    }
}

struct RestTimerBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let end = model.restEndsAt {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let remaining = Int(end.timeIntervalSince(context.date).rounded(.up))
                HStack(spacing: 12) {
                    if remaining > 0 {
                        VStack(alignment: .leading, spacing: 2) {
                            BoardCaption("Rest")
                            Text(Fmt.timer(remaining))
                                .font(.board(.title))
                                .contentTransition(.numericText(countsDown: true))
                                .animation(.snappy, value: remaining)
                            ProgressView(value: Double(model.restTotal - remaining), total: Double(max(model.restTotal, 1)))
                                .tint(.green)
                                .frame(width: 84)
                        }
                        Spacer(minLength: 0)
                        Button("−15") { model.adjustRest(by: -15) }.buttonStyle(.bordered)
                        Button("+15") { model.adjustRest(by: 15) }.buttonStyle(.bordered)
                        Button { model.stopRest() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Skip rest")
                    } else {
                        JudgeLights(lit: true, size: 7)
                        VStack(alignment: .leading, spacing: 0) {
                            BoardCaption("Rest over")
                            Text("Bar is loaded").font(.headline)
                        }
                        Spacer()
                        Button("Dismiss") { model.stopRest() }.buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 22)
                .modifier(FloatingGlass())
                .sensoryFeedback(.warning, trigger: remaining <= 0)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .padding(.horizontal)
                .padding(.bottom, 4)
            }
        }
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}


// MARK: - Attempt card

private struct AttemptCardHeader: View {
    let dayName: String
    let date: Date
    let duration: TimeInterval
    let volume: Double
    let unit: WeightUnit
    let workingSets: Int
    let warmups: Int
    let strain: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(dayName).font(.largeTitle.weight(.heavy).width(.condensed))
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    BoardCaption(date.formatted(.dateTime.weekday(.wide)))
                    Text(date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                GridRow {
                    stat("Total", unit.rawValue) { CountUpText(value: volume, format: { Fmt.volume($0) }) }
                    stat("Time", nil) { Text(Fmt.duration(duration)).font(.board(.title2)) }
                }
                GridRow {
                    stat("Sets", warmups > 0 ? "+\(warmups) warm-up" : nil) {
                        CountUpText(value: Double(workingSets), format: { "\(Int($0))" })
                    }
                    stat("Strain", "/ 100") {
                        HStack(spacing: 4) {
                            GlyphIcon(.strainGauge, size: 18).foregroundStyle(.tint)
                            CountUpText(value: Double(strain), format: { "\(Int($0))" })
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func stat<V: View>(_ label: String, _ suffix: String?, @ViewBuilder value: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            BoardCaption(label)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                value()
                if let suffix { Text(suffix).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One exercise's working sets as attempt cells, each with a good-lift light.
private struct AttemptRow: View {
    @Environment(AppModel.self) private var model
    let name: String
    let sets: [SetEntry]
    let isPR: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if isPR {
                    GlyphIcon(.prMedal, size: 14).foregroundStyle(Color(red: 1, green: 0.8, blue: 0.2))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sets) { set in
                        HStack(spacing: 5) {
                            Circle().fill(Color.white).frame(width: 5, height: 5)
                            Text("\(model.format(set.weight, from: set.unit))×\(set.reps)")
                                .font(.board(.subheadline))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Color.black, in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(
                                set.setType == .failure || set.setType == .drop ? Color.red.opacity(0.8) : Color.white.opacity(0.14),
                                lineWidth: 1)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}


/// Floating Liquid Glass capsule (iOS 26+); material capsule on older systems.
struct FloatingGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        }
    }
}
