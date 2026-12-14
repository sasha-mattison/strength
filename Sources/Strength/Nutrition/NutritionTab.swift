import StrengthCore
import SwiftUI

private enum NutritionSheet: Identifiable {
    case goals
    case log(MealSlot)
    case edit(FoodLogEntry)

    var id: String {
        switch self {
        case .goals: "goals"
        case .log(let meal): "log-\(meal.rawValue)"
        case .edit(let e): "edit-\(e.id ?? -1)"
        }
    }
}

struct NutritionTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// Days back from today (0 = today). `today` is refreshed when the day changes, so an app left
    /// open overnight rolls over instead of logging into yesterday.
    @State private var offset = 0
    @State private var today = Date.now
    @State private var profile: NutritionProfile?
    @State private var goal: DailyGoal?
    @State private var entries: [FoodLogEntry] = []
    @State private var loaded = false
    @State private var sheet: NutritionSheet?
    @State private var proteinBanner: String?

    private var date: Date { Calendar.current.date(byAdding: .day, value: -offset, to: today) ?? today }
    private var dayKey: String { date.dayKey() }
    private var isToday: Bool { offset == 0 }
    private var totals: MacroTotals { NutritionCalc.totals(entries) }

    var body: some View {
        NavigationStack {
            List {
                if loaded {
                    if profile == nil {
                        noProfile
                    } else {
                        summary
                        logButton
                        MealRecognitionSetupCard()
                        ForEach(MealSlot.allCases, id: \.self) { mealSection($0) }
                    }
                }
            }
            .themedList(model.palette)
            .navigationTitle("Nutrition")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { daySwitcher }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { sheet = .goals } label: { Image(systemName: "target") }
                        .accessibilityLabel("Nutrition goals")
                    SettingsButton()
                }
            }
            .overlay(alignment: .top) {
                if let proteinBanner {
                    GoodLiftBanner(text: proteinBanner, accessibilityPrefix: "Goal reached")
                        .id(proteinBanner)
                        .padding(.top, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.9, anchor: .top)))
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.3), value: proteinBanner)
            .sensoryFeedback(.success, trigger: proteinBanner) { _, new in new != nil }
            .task(id: "\(model.revision)|\(dayKey)") { load() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = .now }
            .onChange(of: scenePhase) { _, phase in if phase == .active { today = .now } }
            .sheet(item: $sheet) { sheet in
                sheetContent(sheet).appChrome(model)
            }
        }
    }

    // MARK: Sections

    private var noProfile: some View {
        Section {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(model.palette.accent.opacity(0.16))
                        .frame(width: 76, height: 76)
                    Image(systemName: "fork.knife")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(model.palette.accent)
                }
                .accessibilityHidden(true)
                .boardReveal(0)
                VStack(spacing: 8) {
                    Text("Set your goals")
                        .font(.title2.weight(.bold))
                    Text("Enter your height, weight and activity to get daily calorie and macro targets.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .boardReveal(1)
                Button { sheet = .goals } label: {
                    Label("Get started", systemImage: "arrow.right")
                        .labelStyle(TrailingIconLabel())
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .boardReveal(2)
            }
            .padding(.vertical, 24)
            .padding(.horizontal, 8)
        }
        .themedRow(model.palette)
    }

    private var summary: some View {
        Section {
            if let goal {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        BoardCaption(isToday ? "Eaten today" : "Eaten")
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            CountUpText(value: totals.kcal, format: NumberText.whole, font: .board(.largeTitle, weight: .heavy))
                            Text("/ \(goal.kcal.formatted()) kcal")
                                .font(.board(.title3, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        let remaining = Double(goal.kcal) - totals.kcal
                        Text(remaining >= 0 ? "\(NumberText.whole(remaining)) kcal left" : "\(NumberText.whole(-remaining)) kcal over")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(remaining >= 0 ? Color.secondary : Color.red)
                    }
                    MacroBar(label: "Protein", value: totals.protein, goal: goal.protein, tint: model.palette.accent)
                    MacroBar(label: "Carbs", value: totals.carbs, goal: goal.carbs, tint: model.palette.accent.opacity(0.7))
                    MacroBar(label: "Fat", value: totals.fat, goal: goal.fat, tint: model.palette.accent.opacity(0.45))
                }
                .padding(.vertical, 6)
                .boardReveal()
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Log your weight").font(.headline)
                    Text("Targets need a body weight. Add one in your goals.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Open goals") { sheet = .goals }
                }
                .padding(.vertical, 4)
            }
        }
        .themedRow(model.palette)
    }

    private var logButton: some View {
        Section {
            Button { sheet = .log(defaultMeal) } label: {
                Label("Log food", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private func mealSection(_ meal: MealSlot) -> some View {
        let items = entries.filter { $0.meal == meal }
        let kcal = NutritionCalc.totals(items).kcal
        return Section {
            ForEach(items) { entry in
                Button { sheet = .edit(entry) } label: { EntryRow(entry: entry) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { sheet = .edit(entry) } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { delete(entry) } label: { Label("Remove", systemImage: "trash") }
                    }
            }
            .onDelete { offsets in
                let ids = offsets.compactMap { items[$0].id }
                model.perform { for id in ids { try model.db.deleteEntry(id: id) } }
            }
            Button { sheet = .log(meal) } label: {
                Label("Add to \(meal.title)", systemImage: "plus.circle")
                    .font(.subheadline)
            }
        } header: {
            HStack {
                Text(meal.title)
                Spacer()
                if !items.isEmpty {
                    Text("\(NumberText.whole(kcal)) kcal").font(.board(.caption, weight: .semibold))
                }
            }
        }
        .themedRow(model.palette)
    }

    private var daySwitcher: some View {
        HStack(spacing: 4) {
            Button { shiftDay(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous day")
            Button { offset = 0 } label: {
                Text(dayLabel).font(.subheadline.weight(.semibold)).fixedSize()
            }
            .buttonStyle(.plain)
            .accessibilityHint("Go to today")
            Button { shiftDay(1) } label: { Image(systemName: "chevron.right") }
                .disabled(isToday)
                .accessibilityLabel("Next day")
        }
    }

    private var dayLabel: String {
        if offset == 0 { return "Today" }
        if offset == 1 { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Breakfast before 11, lunch before 15, dinner 17–21, otherwise snacks.
    private var defaultMeal: MealSlot {
        guard isToday else { return .snacks }
        switch Calendar.current.component(.hour, from: .now) {
        case 4..<11: return .breakfast
        case 11..<15: return .lunch
        case 17..<22: return .dinner
        default: return .snacks
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: NutritionSheet) -> some View {
        switch sheet {
        case .goals:
            NavigationStack { GoalsView(showsCancel: true) }
        case .log(let meal):
            LogSheet(day: dayKey, meal: meal)
        case .edit(let entry):
            NavigationStack {
                EntryEditor(draft: entry, food: nil) { updated in
                    let ok = model.perform({ try model.db.updateEntry(updated) }) != nil
                    if ok { self.sheet = nil }
                    return ok
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.sheet = nil } }
                }
                .safeAreaInset(edge: .bottom) {
                    Button(role: .destructive) {
                        delete(entry)
                        self.sheet = nil
                    } label: {
                        Label("Remove from \(entry.meal.title)", systemImage: "trash")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.red)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    // MARK: Data

    private func delete(_ entry: FoodLogEntry) {
        guard let id = entry.id else { return }
        withAnimation { _ = model.perform { try model.db.deleteEntry(id: id) } }
    }

    private func shiftDay(_ by: Int) {
        offset = max(offset - by, 0)
    }

    private func load() {
        profile = model.read { try model.db.nutritionProfile() } ?? nil
        goal = model.read { try model.db.goal(for: dayKey) } ?? nil
        entries = model.read { try model.db.entries(day: dayKey) } ?? []
        loaded = true
        checkProteinGoal()
    }

    /// The good-lift moment fires once per day, the first time today's protein reaches its goal.
    private func checkProteinGoal() {
        guard isToday, let goal, goal.protein > 0, totals.protein >= Double(goal.protein) else { return }
        let key = "proteinGoal-\(dayKey)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        proteinBanner = "Protein goal"
        Task {
            try? await Task.sleep(for: .seconds(3))
            proteinBanner = nil
        }
    }
}

// MARK: - Rows

private struct EntryRow: View {
    let entry: FoodLogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(NumberText.whole(entry.kcal)).font(.board(.body))
            Text("kcal").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if let label = entry.servingLabel { parts.append(label) } else if entry.grams > 0 { parts.append("\(NumberText.short(entry.grams)) g") }
        parts.append("P \(NumberText.whole(entry.protein)) · C \(NumberText.whole(entry.carbs)) · F \(NumberText.whole(entry.fat))")
        if entry.estimated { parts.append("est.") }
        return parts.joined(separator: " · ")
    }
}

/// A macro's grams against its goal. The fill grows in when the tab opens (fade only with Reduce Motion).
private struct MacroBar: View {
    let label: String
    let value: Double
    let goal: Int
    let tint: Color
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.revealEpoch) private var epoch

    private var fraction: Double {
        guard goal > 0, value.isFinite else { return 0 }
        return min(max(value / Double(goal), 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                BoardCaption(label)
                Spacer()
                Text("\(NumberText.whole(value)) / \(goal) g").font(.board(.footnote, weight: .semibold))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(tint)
                        .frame(width: geo.size.width * (shown || reduceMotion ? fraction : 0))
                        .opacity(shown || !reduceMotion ? 1 : 0)
                }
            }
            .frame(height: 8)
            .animation(.smooth(duration: 0.5), value: fraction)
        }
        .onAppear(perform: play)
        .onChange(of: epoch) { replay(hide: { shown = false }, show: play) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(NumberText.whole(value)) of \(goal) grams")
    }

    private func play() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.7).delay(0.15)) { shown = true }
    }
}

/// Title first, icon after — for forward-moving call-to-action buttons.
private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.title
            configuration.icon
        }
    }
}
