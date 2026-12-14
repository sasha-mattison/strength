import StrengthCore
import SwiftUI

/// Searchable list of all exercises with an equipment filter and custom-exercise creation.
struct ExercisePicker: View {
    let title: String
    let onPick: (Exercise) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var equipment: String?
    @State private var equipmentKinds: [String] = []
    @State private var results: [Exercise] = []
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            FilterChip(label: "All", selected: equipment == nil) { equipment = nil }
                            ForEach(equipmentKinds, id: \.self) { kind in
                                FilterChip(label: kind.capitalized, selected: equipment == kind) { equipment = kind }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                }
                .themedRow(model.palette)

                Section {
                    Button {
                        creating = true
                    } label: {
                        Label("New custom exercise", systemImage: "plus.circle")
                    }
                    ForEach(results) { ex in
                        Button {
                            onPick(ex)
                            dismiss()
                        } label: {
                            ExerciseLabel(exercise: ex)
                        }
                        .foregroundStyle(.primary)
                    }
                    if results.isEmpty {
                        Text("No exercises match.").foregroundStyle(.secondary)
                    }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search 800+ exercises")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task { equipmentKinds = model.read { try model.db.equipmentKinds() } ?? [] }
            .task(id: "\(query)|\(equipment ?? "")|\(model.revision)") {
                results = model.read { try model.db.searchExercises(query: query, equipment: equipment) } ?? []
            }
            .sheet(isPresented: $creating) {
                CustomExerciseForm(initialName: query, equipmentKinds: equipmentKinds) { ex in
                    onPick(ex)
                    dismiss()
                }
                .appChrome(model)
            }
        }
    }
}

struct ExerciseLabel: View {
    let exercise: Exercise
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(exercise.name)
            HStack(spacing: 6) {
                if exercise.isCustom { Text("Custom").foregroundStyle(.tint) }
                if let eq = exercise.equipment { Text(eq.capitalized) }
                if let m = exercise.mechanic { Text("· \(m.capitalized)") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

struct FilterChip: View {
    let label: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct CustomExerciseForm: View {
    let initialName: String
    let equipmentKinds: [String]
    let onCreate: (Exercise) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var equipment = "barbell"
    @State private var isBodyweight = false
    @State private var countDouble = false
    @State private var isolation = false
    @State private var muscles: Set<Muscle> = []

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                NavigationLink {
                    MusclePicker(selection: $muscles)
                } label: {
                    LabeledContent("Muscles worked", value: muscles.isEmpty ? "None" : muscles.map(\.label).sorted().joined(separator: ", "))
                }
                Picker("Equipment", selection: $equipment) {
                    ForEach(equipmentKinds, id: \.self) { Text($0.capitalized).tag($0) }
                }
                .onChange(of: equipment) { _, eq in
                    countDouble = eq == "dumbbell"
                    isBodyweight = eq == "body only"
                }
                Toggle("Isolation exercise", isOn: $isolation)
                Toggle("Weight is added to bodyweight", isOn: $isBodyweight)
                Toggle("Count weight ×2 for volume", isOn: $countDouble)
            }
            .themedList(model.palette)
            .navigationTitle("New Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        if let ex = model.perform({ () throws -> Exercise in
                            var ex = try model.db.createCustomExercise(
                                name: trimmed, equipment: equipment, isBodyweight: isBodyweight,
                                countDouble: countDouble, isolation: isolation)
                            ex.primaryMuscles = muscles.map(\.rawValue).sorted()
                            try model.db.saveExercise(ex)
                            return ex
                        }) {
                            dismiss()
                            onCreate(ex)
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { name = initialName }
        }
    }
}

/// Per-exercise rules: progression, rest, and volume counting.
struct ExerciseSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var exercise: Exercise
    @State private var incrementText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(exercise.name).font(.headline)
                    if let eq = exercise.equipment {
                        LabeledContent("Equipment", value: eq.capitalized)
                    }
                }
                .themedRow(model.palette)

                Section {
                    Stepper("Rep target: \(exercise.repTarget)", value: $exercise.repTarget, in: 1...30)
                    HStack {
                        Text("Increment")
                        Spacer()
                        TextField("5", text: $incrementText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        Picker("", selection: $exercise.incrementUnit) {
                            ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 100)
                    }
                } header: {
                    Text("Double progression")
                } footer: {
                    Text("When every working set reaches \(exercise.repTarget) reps, the app suggests adding \(Fmt.weight(Double(incrementText) ?? exercise.increment)) \(exercise.incrementUnit.rawValue) next time.")
                }
                .themedRow(model.palette)

                Section {
                    NavigationLink {
                        MusclePicker(selection: Binding(
                            get: { Set(exercise.primaryMuscles.compactMap(Muscle.init(rawValue:))) },
                            set: { exercise.primaryMuscles = $0.map(\.rawValue).sorted() }))
                    } label: {
                        LabeledContent("Primary", value: exercise.primaryMuscles.isEmpty ? "None" : exercise.primaryMuscles.map(\.capitalized).joined(separator: ", "))
                    }
                    NavigationLink {
                        MusclePicker(selection: Binding(
                            get: { Set(exercise.secondaryMuscles.compactMap(Muscle.init(rawValue:))) },
                            set: { exercise.secondaryMuscles = $0.map(\.rawValue).sorted() }))
                    } label: {
                        LabeledContent("Secondary", value: exercise.secondaryMuscles.isEmpty ? "None" : exercise.secondaryMuscles.map(\.capitalized).joined(separator: ", "))
                    }
                } header: {
                    Text("Muscles")
                } footer: {
                    Text("Used for muscle freshness and load. Primary muscles get full credit for a set, secondary half.")
                }
                .themedRow(model.palette)

                Section("Rest") {
                    Stepper("Rest: \(Fmt.timer(exercise.restSeconds))", value: $exercise.restSeconds, in: 0...600, step: 15)
                }
                .themedRow(model.palette)

                Section {
                    Toggle("Count weight ×2 for volume", isOn: $exercise.countDouble)
                    Toggle("Weight is added to bodyweight", isOn: $exercise.isBodyweight)
                } header: {
                    Text("Volume")
                } footer: {
                    Text("Use ×2 for dumbbells logged per dumbbell. Bodyweight exercises count only added load.")
                }
                .themedRow(model.palette)

                if !exercise.instructions.isEmpty {
                    Section("Instructions") {
                        ForEach(Array(exercise.instructions.enumerated()), id: \.offset) { i, step in
                            Text("\(i + 1). \(step)").font(.callout)
                        }
                    }
                    .themedRow(model.palette)
                }
            }
            .themedList(model.palette)
            .navigationTitle("Exercise Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let inc = Double(incrementText.replacingOccurrences(of: ",", with: ".")),
                           inc.isFinite, inc >= 0, inc <= Input.maxIncrement {
                            exercise.increment = inc
                        }
                        model.perform { try model.db.saveExercise(exercise) }
                        dismiss()
                    }
                }
            }
            .onAppear { incrementText = Fmt.weight(exercise.increment) }
        }
    }
}

/// Edit or delete a logged set.
struct SetEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var set: SetEntry
    @State private var weightText = ""
    @State private var repsText = ""
    @State private var noteText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Weight")
                        Spacer()
                        TextField("0", text: $weightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                        Picker("", selection: $set.unit) {
                            ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 100)
                    }
                    HStack {
                        Text("Reps")
                        Spacer()
                        TextField("0", text: $repsText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    Picker("Set type", selection: $set.setType) {
                        ForEach(SetType.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("Completed", isOn: $set.completed)
                    TextField("Note", text: $noteText, axis: .vertical)
                }
                .themedRow(model.palette)

                Section {
                    Button("Delete set", role: .destructive) {
                        if let id = set.id { model.perform { try model.db.deleteSet(id: id) } }
                        dismiss()
                    }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle("Set \(set.setIndex + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        set.weight = Input.weight(weightText) ?? set.weight
                        set.reps = Input.reps(repsText) ?? set.reps
                        let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                        set.note = note.isEmpty ? nil : note
                        model.perform { try model.db.updateSet(set) }
                        dismiss()
                    }
                }
            }
            .onAppear {
                weightText = Fmt.weight(set.weight)
                repsText = String(set.reps)
                noteText = set.note ?? ""
            }
        }
    }
}

func parseWeight(_ text: String) -> Double? { Input.weight(text) }

struct MusclePicker: View {
    @Binding var selection: Set<Muscle>
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(Muscle.allCases) { m in
                Button {
                    if selection.contains(m) { selection.remove(m) } else { selection.insert(m) }
                } label: {
                    HStack {
                        Text(m.label).foregroundStyle(.primary)
                        Spacer()
                        if selection.contains(m) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle("Muscles")
    }
}
