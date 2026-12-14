import StrengthCore
import SwiftUI

/// Parses typed numbers ("72,5" → 72.5). Returns nil for empty, non-numeric, non-finite or
/// out-of-range text, so a bad keystroke never reaches the maths.
enum NumberText {
    static func parse(_ text: String, in range: ClosedRange<Double>) -> Double? {
        guard let v = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              v.isFinite, range.contains(v) else { return nil }
        return v
    }

    static func int(_ text: String, in range: ClosedRange<Int>) -> Int? {
        guard let v = Int(text.trimmingCharacters(in: .whitespaces)), range.contains(v) else { return nil }
        return v
    }

    /// "1,840"; "—" for non-finite values.
    static func whole(_ v: Double) -> String {
        guard v.isFinite, abs(v) < 1e9 else { return "—" }
        return Int(v.rounded()).formatted()
    }

    /// "72.5" (at most one decimal).
    static func short(_ v: Double) -> String {
        guard v.isFinite, abs(v) < 1e9 else { return "—" }
        return Fmt.weight((v * 10).rounded() / 10)
    }
}

extension MealSlot {
    var title: String { rawValue.capitalized }
}

/// Profile, goal preset, macro mode and weigh-in. Nothing is written until Save, and Save needs
/// real values for sex, birth year, height and weight: the default profile is never stored.
struct GoalsView: View {
    var showsCancel = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var loaded = false
    @State private var saving = false
    @State private var existing: NutritionProfile?
    @State private var lastWeighIn: BodyWeight?

    @State private var sex: Sex?
    @State private var birthYear = ""
    @State private var height = ""
    @State private var weight = ""
    @State private var activity: ActivityLevel = .moderate
    @State private var preset: GoalPreset = .maintain
    @State private var customKcal = ""
    @State private var cutPercent: Double = -20
    @State private var bulkPercent: Double = 10
    @State private var macroMode: MacroMode = .preset
    @State private var proteinPerLb: Double = 1.0
    @State private var fatPercent: Double = 25
    @State private var customProtein = ""
    @State private var customCarbs = ""
    @State private var customFat = ""
    @State private var retarget = true
    /// Units for this screen only; tap the unit to switch. Remembered between visits.
    @AppStorage("goals.heightMetric") private var heightMetricStored: Bool?
    @AppStorage("goals.weightUnit") private var weightUnitStored: WeightUnit?

    private static let cmPerInch = 2.54
    private var thisYear: Int { Calendar.current.component(.year, from: .now) }
    private var heightMetric: Bool { heightMetricStored ?? (model.unit == .kg) }
    private var weightUnit: WeightUnit { weightUnitStored ?? model.unit }

    // MARK: Validated inputs

    private var weightKg: Double? {
        guard let w = Input.weight(weight), w > 0 else { return nil }
        let kg = weightUnit.convert(w, to: .kg)
        return (30...300).contains(kg) ? kg : nil
    }

    private var heightCm: Double? {
        guard let h = NumberText.parse(height, in: 1...1000) else { return nil }
        let cm = heightMetric ? h : h * Self.cmPerInch
        return (100...250).contains(cm) ? cm : nil
    }

    private var year: Int? { NumberText.int(birthYear, in: 1900...(thisYear - 13)) }

    /// The profile as typed, or nil while anything required is missing or out of range.
    private var draft: NutritionProfile? {
        guard let sex, let year, let heightCm else { return nil }
        var kcal: Int?
        if preset == .custom {
            guard let k = NumberText.int(customKcal, in: 800...10000) else { return nil }
            kcal = k
        }
        var p: Int?, c: Int?, f: Int?
        if macroMode == .custom {
            guard let pp = NumberText.int(customProtein, in: 0...1000),
                  let cc = NumberText.int(customCarbs, in: 0...1000),
                  let ff = NumberText.int(customFat, in: 0...1000) else { return nil }
            (p, c, f) = (pp, cc, ff)
        }
        var profile = existing ?? NutritionProfile(sex: sex, birthYear: year, heightCm: heightCm, activity: activity, preset: preset)
        profile.sex = sex
        profile.birthYear = year
        profile.heightCm = heightCm
        profile.activity = activity
        profile.preset = preset
        profile.customKcal = kcal ?? existing?.customKcal
        profile.cutPercent = cutPercent
        profile.bulkPercent = bulkPercent
        profile.macroMode = macroMode
        profile.proteinPerLb = proteinPerLb
        profile.fatPercent = fatPercent
        if macroMode == .custom {
            (profile.customProtein, profile.customCarbs, profile.customFat) = (p, c, f)
        }
        profile.retargetOnWeighIn = retarget
        return profile
    }

    private var canSave: Bool { draft != nil && weightKg != nil }

    // MARK: Body

    var body: some View {
        Form {
            if loaded && existing == nil {
                Section {
                    Text("Enter your details to work out daily calorie and macro targets.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .themedRow(model.palette)
            }

            Section {
                Picker("Sex", selection: $sex) {
                    Text("Male").tag(Sex?.some(.male))
                    Text("Female").tag(Sex?.some(.female))
                }
                .pickerStyle(.segmented)
                numberRow("Birth year", text: $birthYear, suffix: nil, prompt: "1990", keyboard: .numberPad,
                          valid: year != nil)
                numberRow("Height", text: $height, prompt: heightMetric ? "178" : "70",
                          keyboard: .decimalPad, valid: heightCm != nil) {
                    unitToggle(heightMetric ? "cm" : "in", label: "Height unit", action: toggleHeightUnit)
                }
                Picker("Activity", selection: $activity) {
                    ForEach(ActivityLevel.allCases, id: \.self) { Text(activityLabel($0)).tag($0) }
                }
            } header: {
                Text("Profile")
            } footer: {
                Text(heightMetric ? "Height in centimetres. Tap cm to switch to inches."
                                  : "Height in inches (5 ft 10 in = 70). Tap in to switch to cm.")
            }
            .themedRow(model.palette)

            Section {
                numberRow("Weight", text: $weight, prompt: weightUnit == .lb ? "180" : "80",
                          keyboard: .decimalPad, valid: weightKg != nil) {
                    unitToggle(weightUnit.rawValue, label: "Weight unit", action: toggleWeightUnit)
                }
                Toggle("Update targets on weigh-in", isOn: $retarget)
            } header: {
                Text("Body weight")
            } footer: {
                if let lastWeighIn {
                    Text("Last weigh-in \(NumberText.short(lastWeighIn.unit.convert(lastWeighIn.weight, to: weightUnit))) \(weightUnit.rawValue) on \(lastWeighIn.day). A changed weight is logged as today's weigh-in when you save.")
                } else {
                    Text("Saved as today's weigh-in.")
                }
            }
            .themedRow(model.palette)

            Section("Goal") {
                Picker("Goal", selection: $preset) {
                    Text("Cut").tag(GoalPreset.cut)
                    Text("Maintain").tag(GoalPreset.maintain)
                    Text("Bulk").tag(GoalPreset.bulk)
                    Text("Custom").tag(GoalPreset.custom)
                }
                .pickerStyle(.segmented)
                switch preset {
                case .cut:
                    Stepper("Deficit \(Int(cutPercent))%", value: $cutPercent, in: -40...(-5), step: 5)
                case .bulk:
                    Stepper("Surplus +\(Int(bulkPercent))%", value: $bulkPercent, in: 5...25, step: 5)
                case .custom:
                    numberRow("Calories", text: $customKcal, suffix: "kcal", prompt: "2500", keyboard: .numberPad,
                              valid: NumberText.int(customKcal, in: 800...10000) != nil)
                case .maintain:
                    EmptyView()
                }
            }
            .themedRow(model.palette)

            Section {
                Picker("Macros", selection: $macroMode) {
                    Text("Preset").tag(MacroMode.preset)
                    Text("Custom").tag(MacroMode.custom)
                }
                .pickerStyle(.segmented)
                if macroMode == .preset {
                    Stepper("Protein \(String(format: "%.1f", proteinPerLb)) g per lb", value: $proteinPerLb, in: 0.6...1.2, step: 0.1)
                    Stepper("Fat \(Int(fatPercent))% of calories", value: $fatPercent, in: 15...40, step: 5)
                } else {
                    numberRow("Protein", text: $customProtein, suffix: "g", prompt: "180", keyboard: .numberPad,
                              valid: NumberText.int(customProtein, in: 0...1000) != nil)
                    numberRow("Carbs", text: $customCarbs, suffix: "g", prompt: "250", keyboard: .numberPad,
                              valid: NumberText.int(customCarbs, in: 0...1000) != nil)
                    numberRow("Fat", text: $customFat, suffix: "g", prompt: "70", keyboard: .numberPad,
                              valid: NumberText.int(customFat, in: 0...1000) != nil)
                }
            } header: {
                Text("Macros")
            } footer: {
                Text(macroMode == .preset ? "Carbs take the remaining calories." : "Gram targets for each day.")
            }
            .themedRow(model.palette)

            Section {
                if let p = draft, let kg = weightKg {
                    let t = NutritionCalc.targets(profile: p, weightKg: kg, on: .now)
                    targetRow("Maintenance", NutritionCalc.maintenanceKcal(profile: p, weightKg: kg, on: .now), unit: "kcal")
                    targetRow("Daily target", Double(t.kcal), unit: "kcal", bold: true)
                    targetRow("Protein", Double(t.protein), unit: "g")
                    targetRow("Carbs", Double(t.carbs), unit: "g")
                    targetRow("Fat", Double(t.fat), unit: "g")
                } else {
                    Text("Fill in sex, birth year, height and weight to see your targets.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Targets")
            } footer: {
                Text("Maintenance uses the Mifflin–St Jeor estimate × activity.")
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle("Nutrition goals")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(!canSave || saving)
            }
        }
        .task { if !loaded { load() } }
    }

    // MARK: Rows

    private func numberRow(_ title: String, text: Binding<String>, suffix: String?, prompt: String,
                           keyboard: UIKeyboardType, valid: Bool) -> some View {
        numberRow(title, text: text, prompt: prompt, keyboard: keyboard, valid: valid) {
            if let suffix { Text(suffix).foregroundStyle(.secondary) }
        }
    }

    private func numberRow<Trailing: View>(_ title: String, text: Binding<String>, prompt: String,
                                           keyboard: UIKeyboardType, valid: Bool,
                                           @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, text: text, prompt: Text(prompt))
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .font(.board(.body, weight: .semibold))
                .foregroundStyle(text.wrappedValue.isEmpty || valid ? Color.primary : Color.red)
                .frame(maxWidth: 110)
            trailing()
        }
    }

    /// The unit after a field, as a small tappable pill: tap to flip units.
    private func unitToggle(_ unit: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(unit).contentTransition(.interpolate)
                Image(systemName: "arrow.left.arrow.right").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(model.palette.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(model.palette.accent.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.selection, trigger: unit)
        .accessibilityLabel(label)
        .accessibilityValue(unit == "in" ? "inches" : unit == "cm" ? "centimetres" : unit == "lb" ? "pounds" : "kilograms")
        .accessibilityHint("Switches units")
    }

    /// Flip inches ⇄ cm, converting whatever is typed.
    private func toggleHeightUnit() {
        let toMetric = !heightMetric
        if let h = NumberText.parse(height, in: 1...1000) {
            height = NumberText.short(toMetric ? h * Self.cmPerInch : h / Self.cmPerInch)
        }
        withAnimation(.snappy(duration: 0.2)) { heightMetricStored = toMetric }
    }

    /// Flip lb ⇄ kg, converting whatever is typed.
    private func toggleWeightUnit() {
        let to: WeightUnit = weightUnit == .lb ? .kg : .lb
        if let w = Input.weight(weight) {
            weight = NumberText.short(weightUnit.convert(w, to: to))
        }
        withAnimation(.snappy(duration: 0.2)) { weightUnitStored = to }
    }

    private func targetRow(_ title: String, _ value: Double, unit: String, bold: Bool = false) -> some View {
        HStack {
            Text(title).fontWeight(bold ? .semibold : .regular)
            Spacer()
            Text(NumberText.whole(value)).font(.board(bold ? .title3 : .body, weight: bold ? .heavy : .bold))
            Text(unit).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func activityLabel(_ a: ActivityLevel) -> String {
        switch a {
        case .sedentary: "Sedentary"
        case .light: "Light"
        case .moderate: "Moderate"
        case .very: "Very active"
        case .extra: "Extra active"
        }
    }

    // MARK: Load and save

    private func load() {
        loaded = true
        lastWeighIn = model.read { try model.db.bodyWeights() }?.last
        if let w = lastWeighIn {
            weight = NumberText.short(w.unit.convert(w.weight, to: weightUnit))
        }
        guard let p = model.read({ try model.db.nutritionProfile() }) ?? nil else { return }
        existing = p
        sex = p.sex
        birthYear = String(p.birthYear)
        height = NumberText.short(heightMetric ? p.heightCm : p.heightCm / Self.cmPerInch)
        activity = p.activity
        preset = p.preset
        customKcal = p.customKcal.map(String.init) ?? ""
        cutPercent = min(max(p.cutPercent, -40), -5)
        bulkPercent = min(max(p.bulkPercent, 5), 25)
        macroMode = p.macroMode
        proteinPerLb = min(max(p.proteinPerLb, 0.6), 1.2)
        fatPercent = min(max(p.fatPercent, 15), 40)
        customProtein = p.customProtein.map(String.init) ?? ""
        customCarbs = p.customCarbs.map(String.init) ?? ""
        customFat = p.customFat.map(String.init) ?? ""
        retarget = p.retargetOnWeighIn
    }

    private func save() {
        guard !saving, let profile = draft, weightKg != nil, let w = Input.weight(weight) else { return }
        saving = true
        // Log a weigh-in only when the weight actually changed (switching units alone doesn't count).
        let logWeight = lastWeighIn.map { last in
            abs(last.unit.convert(last.weight, to: weightUnit) - w) >= 0.05
        } ?? true
        let unit = weightUnit
        let saved: Void? = model.perform {
            // Weight first: saving the profile then writes today's goal from it.
            if logWeight { try model.db.logBodyWeight(w, unit: unit) }
            try model.db.saveNutritionProfile(profile)
        }
        if saved != nil { dismiss() } else { saving = false }
    }
}
