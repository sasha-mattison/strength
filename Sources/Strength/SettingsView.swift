import StrengthCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var exportURL: URL?
    @State private var exportCount = 0

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Picker("Weight unit", selection: $model.unit) {
                        ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Units")
                } footer: {
                    Text("Sets keep the unit they were logged in; everything is converted for display.")
                }
                .themedRow(model.palette)

                Section("Nutrition") {
                    NavigationLink {
                        GoalsView()
                    } label: {
                        Label("Nutrition goals", systemImage: "target")
                    }
                }
                .themedRow(model.palette)

                MealRecognitionSettingsSection()

                Section("App icon") {
                    AppIconPicker()
                }
                .themedRow(model.palette)

                Section {
                    Toggle("Auto-update templates", isOn: $model.autoUpdateTemplate)
                } header: {
                    Text("Workouts")
                } footer: {
                    Text("When you finish a workout, save its exercises, order, set counts and supersets back to the day's template without asking.")
                }
                .themedRow(model.palette)

                Section("Theme") {
                    Picker("Theme", selection: $model.theme) {
                        ForEach(ThemePreset.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Appearance", selection: $model.appearance) {
                        ForEach(AppearanceChoice.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(model.palette.scheme != nil)
                    HStack(spacing: 14) {
                        ForEach(AccentChoice.allCases) { choice in
                            Button {
                                model.accent = choice
                            } label: {
                                Circle()
                                    .fill(choice.color)
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        if model.accent == choice {
                                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.rawValue.capitalized)
                        }
                    }
                    .padding(.vertical, 4)
                    Picker("Text size", selection: $model.fontSize) {
                        ForEach(FontSizeChoice.allCases) { Text($0.label).tag($0) }
                    }
                }
                .themedRow(model.palette)

                Section {
                    HStack(spacing: 3) {
                        ForEach(0...5, id: \.self) { level in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(model.palette.heatColor(level: level))
                                .frame(width: 22, height: 22)
                        }
                    }
                } header: {
                    Text("Heatmap preview")
                }
                .themedRow(model.palette)

                Section {
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("Export all sets as CSV", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        ProgressView()
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("\(exportCount) sets from finished workouts.")
                }
                .themedRow(model.palette)
            }
            .themedList(model.palette)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { prepareExport() }
        }
    }

    private func prepareExport() {
        guard let rows = model.read({ try model.db.exportRows() }) else { return }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("strength-\(df.string(from: .now)).csv")
        do {
            try CSVExport.make(rows).write(to: url, atomically: true, encoding: .utf8)
            exportCount = rows.count
            exportURL = url
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }
}
