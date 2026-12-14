import StrengthCore
import SwiftUI

/// Capture sheet for one meal: Photo · Barcode · Label · Describe · Search, plus manual entry.
struct LogSheet: View {
    let day: String
    let meal: MealSlot

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searching = false
    @State private var results: [Food] = []
    @State private var searched = false
    @State private var scanningLabel = false
    @State private var scanningBarcode = false

    init(day: String, meal: MealSlot) {
        self.day = day
        self.meal = meal
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 4) {
                        CaptureButton(title: "Photo", icon: "camera", enabled: false) {}
                        CaptureButton(title: "Barcode", icon: "barcode.viewfinder", enabled: true) { scanningBarcode = true }
                        CaptureButton(title: "Label", icon: "doc.text.viewfinder", enabled: true) { scanningLabel = true }
                        CaptureButton(title: "Describe", icon: "text.bubble", enabled: false) {}
                        CaptureButton(title: "Search", icon: "magnifyingglass", enabled: true) { searching = true }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6))
                }
                .themedRow(model.palette)

                MealRecognitionSetupCard()

                Section {
                    ForEach(results) { food in
                        NavigationLink(value: food) { FoodRow(food: food) }
                    }
                    if searched && results.isEmpty {
                        Text(query.trimmingCharacters(in: .whitespaces).isEmpty
                             ? "Foods you log show up here."
                             : "No foods match “\(query)”. Try fewer words, or add it manually.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(query.trimmingCharacters(in: .whitespaces).isEmpty ? "Recent" : "Results")
                }
                .themedRow(model.palette)

                Section {
                    NavigationLink {
                        EntryEditor(draft: manualDraft, food: nil, onSave: save)
                    } label: {
                        Label("Add manually", systemImage: "square.and.pencil")
                    }
                } footer: {
                    Text("Type in calories and macros yourself.")
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle("Log \(meal.title)")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searching,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods")
            .autocorrectionDisabled()
            .navigationDestination(for: Food.self) { food in
                EntryEditor(draft: draft(for: food), food: food, onSave: save)
            }
            .navigationDestination(isPresented: $scanningLabel) {
                LabelScanView(makeDraft: { draft(for: $0, origin: .label) }, onSave: save)
            }
            .navigationDestination(isPresented: $scanningBarcode) {
                BarcodeScanView(makeDraft: { draft(for: $0, origin: .barcode) }, onSave: save(_:food:),
                                makeLabelDraft: { draft(for: $0, origin: .label) }, onLabelSave: { save($0) })
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task(id: query) {
                if !query.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled else { return }
                results = model.read { try model.db.searchFoods(query) } ?? []
                searched = true
            }
        }
    }

    // MARK: Drafts

    /// Today's entries carry the current time; a past day's carry midday of that day.
    private var loggedAt: Date {
        if day == Date.now.dayKey() { return .now }
        let f = DateFormatter()
        f.calendar = Calendar.current
        f.timeZone = .current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let start = f.date(from: day) else { return .now }
        return Calendar.current.date(byAdding: .hour, value: 12, to: start) ?? start
    }

    private func draft(for food: Food, origin: LogOrigin = .search) -> FoodLogEntry {
        let grams = food.servingGrams.flatMap { $0 > 0 && $0 <= 5000 ? $0 : nil } ?? 100
        let m = NutritionCalc.amount(of: food, grams: grams)
        return FoodLogEntry(day: day, meal: meal, foodId: food.id, name: food.name, grams: grams,
                            kcal: m.kcal, protein: m.protein, carbs: m.carbs, fat: m.fat,
                            origin: origin, loggedAt: loggedAt)
    }

    private var manualDraft: FoodLogEntry {
        FoodLogEntry(day: day, meal: meal, name: "", grams: 0, kcal: 0, protein: 0, carbs: 0, fat: 0,
                     origin: .manual, loggedAt: loggedAt)
    }

    /// Saves an entry for a scanned food, storing the food first if it came from the product data.
    private func save(_ entry: FoodLogEntry, food: Food) -> Bool {
        guard model.perform({ try model.db.addEntry(entry, saving: food) }) != nil else { return false }
        dismiss()
        return true
    }

    private func save(_ entry: FoodLogEntry) -> Bool {
        guard model.perform({ try model.db.addEntry(entry) }) != nil else { return false }
        dismiss()
        return true
    }
}

private struct CaptureButton: View {
    let title: String
    let icon: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3).frame(height: 26)
                Text(title).font(.caption.weight(.semibold))
                Text(enabled ? " " : "Coming soon")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .accessibilityLabel(enabled ? title : "\(title), coming soon")
    }
}

private struct FoodRow: View {
    let food: Food

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(food.name).lineLimit(2)
            HStack(spacing: 4) {
                if let brand = food.brand, !brand.isEmpty { Text(brand) ; Text("·") }
                Text("\(NumberText.whole(food.kcal)) kcal · P \(NumberText.short(food.protein)) · C \(NumberText.short(food.carbs)) · F \(NumberText.short(food.fat)) per 100 g")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

// MARK: - Entry editor

/// Amount and meal for one entry, with live kcal and macros. With a `food`, macros come from the
/// food × grams. Without one, an existing entry scales its own snapshot, and a manual entry takes
/// typed values.
struct EntryEditor: View {
    let food: Food?
    /// Returns true when the entry was saved; on failure Save is enabled again.
    let onSave: (FoodLogEntry) -> Bool

    private enum Amount: Hashable { case grams, servings }

    @Environment(AppModel.self) private var model
    @State private var draft: FoodLogEntry
    @State private var saving = false
    @State private var amount: Amount = .grams
    @State private var gramsText: String
    @State private var servingsText = "1"
    @State private var nameText: String
    @State private var kcalText: String
    @State private var proteinText: String
    @State private var carbsText: String
    @State private var fatText: String

    /// Per-100 g basis: the food, or the entry's own snapshot when editing a logged food.
    private let basis: Food?

    init(draft: FoodLogEntry, food: Food?, onSave: @escaping (FoodLogEntry) -> Bool) {
        self.food = food
        self.onSave = onSave
        _draft = State(initialValue: draft)
        if let food {
            basis = food
        } else if draft.origin != .manual, draft.grams > 0, draft.grams.isFinite {
            let f = 100 / draft.grams
            basis = Food(id: draft.foodId, name: draft.name, source: .custom,
                         kcal: draft.kcal * f, protein: draft.protein * f, carbs: draft.carbs * f, fat: draft.fat * f,
                         fiber: draft.fiber.map { $0 * f }, sugar: draft.sugar.map { $0 * f },
                         sodiumMg: draft.sodiumMg.map { $0 * f })
        } else {
            basis = nil
        }
        _gramsText = State(initialValue: draft.grams > 0 ? NumberText.short(draft.grams) : "")
        let isNew = draft.id == nil
        _nameText = State(initialValue: draft.name)
        _kcalText = State(initialValue: isNew && draft.kcal == 0 ? "" : NumberText.short(draft.kcal))
        _proteinText = State(initialValue: isNew && draft.protein == 0 ? "" : NumberText.short(draft.protein))
        _carbsText = State(initialValue: isNew && draft.carbs == 0 ? "" : NumberText.short(draft.carbs))
        _fatText = State(initialValue: isNew && draft.fat == 0 ? "" : NumberText.short(draft.fat))
    }

    private var servingGrams: Double? {
        guard let g = food?.servingGrams, g.isFinite, g > 0, g <= 5000 else { return nil }
        return g
    }

    /// Valid grams for the current amount mode, or nil.
    private var grams: Double? {
        switch amount {
        case .grams:
            return NumberText.parse(gramsText, in: 0.1...5000)
        case .servings:
            guard let s = NumberText.parse(servingsText, in: 0.01...50), let g = servingGrams else { return nil }
            let total = s * g
            return total > 0 && total <= 5000 ? total : nil
        }
    }

    /// The entry to save, or nil while the input is invalid.
    private var result: FoodLogEntry? {
        var e = draft
        if let basis {
            guard let g = grams else { return nil }
            let m = NutritionCalc.amount(of: basis, grams: g)
            guard [m.kcal, m.protein, m.carbs, m.fat].allSatisfy(\.isFinite) else { return nil }
            e.grams = g
            (e.kcal, e.protein, e.carbs, e.fat) = (m.kcal, m.protein, m.carbs, m.fat)
            e.fiber = basis.fiber.map { $0 * g / 100 }
            e.sugar = basis.sugar.map { $0 * g / 100 }
            e.sodiumMg = basis.sodiumMg.map { $0 * g / 100 }
            if amount == .servings, let s = NumberText.parse(servingsText, in: 0.01...50) {
                e.servingLabel = "\(NumberText.short(s)) × \(food?.servingLabel ?? "serving")"
            } else {
                e.servingLabel = nil
            }
        } else {
            let name = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let kcal = NumberText.parse(kcalText, in: 0...20000) else { return nil }
            func macro(_ t: String) -> Double? {
                t.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : NumberText.parse(t, in: 0...2000)
            }
            guard let p = macro(proteinText), let c = macro(carbsText), let f = macro(fatText) else { return nil }
            let g: Double
            if gramsText.trimmingCharacters(in: .whitespaces).isEmpty { g = 0 } else {
                guard let typed = NumberText.parse(gramsText, in: 0.1...5000) else { return nil }
                g = typed
            }
            e.name = name
            e.grams = g
            (e.kcal, e.protein, e.carbs, e.fat) = (kcal, p, c, f)
        }
        return e
    }

    var body: some View {
        Form {
            Section {
                if let basis {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(basis.name).font(.headline)
                        if let brand = food?.brand, !brand.isEmpty {
                            Text(brand).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    TextField("Name", text: $nameText, prompt: Text("e.g. Protein shake"))
                }
                Picker("Meal", selection: $draft.meal) {
                    ForEach(MealSlot.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            .themedRow(model.palette)

            Section {
                if basis != nil, servingGrams != nil {
                    Picker("Amount", selection: $amount) {
                        Text("Grams").tag(Amount.grams)
                        Text("Servings").tag(Amount.servings)
                    }
                    .pickerStyle(.segmented)
                }
                if amount == .servings, let sg = servingGrams {
                    field("Servings", text: $servingsText, suffix: "× \(food?.servingLabel ?? "serving") (\(NumberText.short(sg)) g)",
                          valid: grams != nil)
                } else {
                    field(basis == nil ? "Grams (optional)" : "Grams", text: $gramsText, suffix: "g",
                          valid: basis == nil ? (gramsText.isEmpty || NumberText.parse(gramsText, in: 0.1...5000) != nil) : grams != nil)
                }
            } header: {
                Text("Amount")
            }
            .themedRow(model.palette)

            Section {
                if let basis {
                    let m = result.map { MacroTotals(kcal: $0.kcal, protein: $0.protein, carbs: $0.carbs, fat: $0.fat) }
                    valueRow("Calories", m?.kcal, unit: "kcal", bold: true)
                    valueRow("Protein", m?.protein, unit: "g")
                    valueRow("Carbs", m?.carbs, unit: "g")
                    valueRow("Fat", m?.fat, unit: "g")
                    Text("Per 100 g: \(NumberText.whole(basis.kcal)) kcal · P \(NumberText.short(basis.protein)) · C \(NumberText.short(basis.carbs)) · F \(NumberText.short(basis.fat))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    field("Calories", text: $kcalText, suffix: "kcal", valid: NumberText.parse(kcalText, in: 0...20000) != nil)
                    field("Protein", text: $proteinText, suffix: "g", valid: macroValid(proteinText))
                    field("Carbs", text: $carbsText, suffix: "g", valid: macroValid(carbsText))
                    field("Fat", text: $fatText, suffix: "g", valid: macroValid(fatText))
                }
            } header: {
                Text("Nutrition")
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle(draft.id == nil ? "Add food" : "Edit entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard !saving, let e = result else { return }
                    saving = true
                    if !onSave(e) { saving = false }
                }
                .disabled(result == nil || saving)
            }
        }
    }

    private func macroValid(_ t: String) -> Bool {
        t.trimmingCharacters(in: .whitespaces).isEmpty || NumberText.parse(t, in: 0...2000) != nil
    }

    private func field(_ title: String, text: Binding<String>, suffix: String, valid: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, text: text, prompt: Text("0"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.board(.body, weight: .semibold))
                .foregroundStyle(text.wrappedValue.isEmpty || valid ? Color.primary : Color.red)
                .frame(maxWidth: 100)
            Text(suffix).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func valueRow(_ title: String, _ value: Double?, unit: String, bold: Bool = false) -> some View {
        HStack {
            Text(title).fontWeight(bold ? .semibold : .regular)
            Spacer()
            Text(value.map(NumberText.whole) ?? "—")
                .font(.board(bold ? .title3 : .body, weight: bold ? .heavy : .bold))
                .contentTransition(.numericText())
            Text(unit).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
