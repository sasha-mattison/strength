import StrengthCore
import SwiftUI

struct TemplatesTab: View {
    @Environment(AppModel.self) private var model
    @State private var days: [DaySummary] = []
    /// False until the first database read, so the empty state never flashes on a cold launch.
    @State private var loaded = false
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if loaded && days.isEmpty {
                    Section {
                        EmptyStateView(
                            illustration: "empty-no-templates",
                            title: "No templates yet",
                            message: "Set up your training days once; every workout starts from them.")
                        Button {
                            model.perform {
                                for name in ["Push", "Pull", "Legs"] { try model.db.addDay(name: name) }
                            }
                        } label: {
                            Label("Create Push, Pull & Legs days", systemImage: "wand.and.stars")
                        }
                    } footer: {
                        Text("Creates three empty days. Then add your exercises to each.")
                    }
                    .themedRow(model.palette)
                }

                Section("Days") {
                    ForEach(days) { summary in
                        NavigationLink(value: summary.day) {
                            VStack(alignment: .leading) {
                                Text(summary.day.name).font(.headline)
                                Text("\(summary.exerciseCount) exercise\(summary.exerciseCount == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onMove { from, to in
                        var ids = days.compactMap(\.day.id)
                        ids.move(fromOffsets: from, toOffset: to)
                        days.move(fromOffsets: from, toOffset: to)
                        model.perform { try model.db.reorderDays(ids) }
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { days[$0].day.id }
                        model.perform { for id in ids { try model.db.deleteDay(id: id) } }
                    }
                    Button {
                        newName = ""
                        naming = true
                    } label: {
                        Label("Add day", systemImage: "plus")
                    }
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle("Templates")
            .navigationDestination(for: Day.self) { day in DayEditor(day: day) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { SettingsButton() }
            }
            .task(id: model.revision) {
                days = model.read { try model.db.daySummaries() } ?? []
                loaded = true
            }
            .alert("New day", isPresented: $naming) {
                TextField("Name (e.g. Upper)", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    model.perform { try model.db.addDay(name: name) }
                }
            }
        }
    }
}

private enum DaySheet: Identifiable {
    case add
    case settings(Exercise)
    var id: String {
        switch self {
        case .add: "add"
        case .settings(let ex): ex.id
        }
    }
}

struct DayEditor: View {
    let day: Day

    @Environment(AppModel.self) private var model
    @State private var rows: [TemplateRow] = []
    @State private var sheet: DaySheet?
    @State private var renaming = false
    @State private var name = ""
    @State private var title = ""

    private var letters: [Int: String] { supersetLetters(rows.map(\.item.supersetGroup)) }

    private func linkedToNext(_ index: Int) -> Bool {
        guard index + 1 < rows.count, let g = rows[index].item.supersetGroup else { return false }
        return rows[index + 1].item.supersetGroup == g
    }

    var body: some View {
        List {
            Section {
                ForEach(rows) { row in
                    let index = rows.firstIndex(where: { $0.id == row.id }) ?? 0
                    HStack {
                        if row.item.supersetGroup != nil {
                            Capsule().fill(.tint).frame(width: 4)
                        }
                        Button { sheet = .settings(row.exercise) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                if let g = row.item.supersetGroup, let letter = letters[g] {
                                    Text("\(rows.filter { $0.item.supersetGroup == g }.count >= 3 ? "Circuit" : "Superset") \(letter)")
                                        .font(.caption2.bold()).foregroundStyle(.tint)
                                }
                                Text(row.exercise.name)
                                Text("\(row.exercise.repTarget) reps → +\(Fmt.weight(row.exercise.increment)) \(row.exercise.incrementUnit.rawValue) · rest \(Fmt.timer(row.exercise.restSeconds))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.primary)
                        Spacer()
                        Stepper(value: Binding(
                            get: { row.item.sets },
                            set: { newValue in
                                var item = row.item
                                item.sets = newValue
                                model.perform { try model.db.updateTemplateItem(item) }
                            }
                        ), in: 1...10) {
                            Text("\(row.item.sets) sets").font(.callout.monospacedDigit())
                        }
                        .fixedSize()
                    }
                    .contextMenu {
                        if index + 1 < rows.count {
                            if linkedToNext(index) {
                                Button { model.perform { try model.db.unlinkTemplateItem(id: rows[index + 1].item.id!) } } label: {
                                    Label("Unlink from next", systemImage: "link.badge.plus")
                                }
                            } else {
                                Button { model.perform { try model.db.linkTemplateItemWithNext(id: row.item.id!) } } label: {
                                    Label("Superset with next", systemImage: "link")
                                }
                            }
                        }
                        if row.item.supersetGroup != nil {
                            Button { model.perform { try model.db.unlinkTemplateItem(id: row.item.id!) } } label: {
                                Label("Remove from superset", systemImage: "xmark.circle")
                            }
                        }
                        Button { sheet = .settings(row.exercise) } label: { Label("Exercise settings", systemImage: "slider.horizontal.3") }
                    }
                }
                .onMove { from, to in
                    var ids = rows.compactMap(\.item.id)
                    ids.move(fromOffsets: from, toOffset: to)
                    rows.move(fromOffsets: from, toOffset: to)
                    model.perform { try model.db.reorderTemplateItems(ids) }
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { rows[$0].item.id }
                    model.perform { for id in ids { try model.db.deleteTemplateItem(id: id) } }
                }

                Button { sheet = .add } label: { Label("Add exercise", systemImage: "plus") }
            } footer: {
                Text("Tap an exercise to change its rep target, increment, rest and muscles. Long-press to superset it with the next exercise. Drag to reorder in Edit mode.")
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .navigationTitle(title.isEmpty ? day.name : title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Rename") {
                    name = title.isEmpty ? day.name : title
                    renaming = true
                }
                EditButton()
            }
        }
        .task(id: model.revision) {
            rows = model.read { try model.db.templateRows(dayId: day.id!) } ?? []
            let summaries = model.read { try model.db.daySummaries() } ?? []
            title = summaries.first { $0.day.id == day.id }?.day.name ?? day.name
        }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .add:
                    ExercisePicker(title: "Add to \(day.name)") { ex in
                        model.perform { try model.db.addTemplateItem(dayId: day.id!, exerciseId: ex.id, sets: 3) }
                    }
                case .settings(let ex):
                    ExerciseSettingsView(exercise: ex)
                }
            }
            .appChrome(model)
        }
        .alert("Rename day", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return }
                model.perform { try model.db.renameDay(id: day.id!, to: trimmed) }
            }
        }
    }
}
