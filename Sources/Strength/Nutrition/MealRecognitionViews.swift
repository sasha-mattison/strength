import StrengthCore
import SwiftUI

/// Settings › "Meal recognition & food data": the USB-installed product data, then the model
/// download with progress, Download / Cancel / Delete.
struct MealRecognitionSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var productBytes = FoodDataLocation.size
    @State private var confirmingDelete = false
    private var manager: ModelManager { ModelManager.shared }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Barcode product data") {
                    Text(productBytes.map { "Installed · \(Int(($0 + 500_000) / 1_000_000)) MB" }
                         ?? "Not installed. Copy it from your computer")
                        .multilineTextAlignment(.trailing)
                }
                Text("Run scripts/install-food-data.sh with the phone connected.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            LabeledContent("Meal recognition model") {
                Text(statusText).foregroundStyle(isFailed ? Color.red : Color.secondary)
                    .multilineTextAlignment(.trailing)
            }
            if case .downloading(let p) = manager.state {
                ModelProgress(progress: p, bytesDone: manager.bytesDone)
            }
            switch manager.state {
            case .notDownloaded, .failed:
                Button {
                    manager.start()
                } label: {
                    Label("\(manager.canResume ? "Resume download" : "Download") (\(ModelManager.totalSizeText))",
                          systemImage: "arrow.down.circle")
                }
            case .downloading:
                Button("Cancel download", role: .cancel) { manager.cancel() }
            case .verifying, .ready:
                EmptyView()
            }
            if manager.hasFiles, manager.state != .verifying {
                Button(role: .destructive) { confirmingDelete = true } label: {
                    Label(manager.isReady ? "Delete model (\(ModelManager.totalSizeText))" : "Delete partial download",
                          systemImage: "trash")
                }
                .confirmationDialog("Delete the meal recognition model?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { manager.delete() }
                } message: {
                    Text("Photo logging needs it. Downloading it again takes \(ModelManager.totalSizeText).")
                }
            }
        } header: {
            Text("Meal recognition & food data")
        } footer: {
            Text("Qwen2.5-VL 3B runs on this iPhone; photos never leave it. Download over Wi-Fi with Strength open.")
        }
        .themedRow(model.palette)
        .onChange(of: scenePhase) { _, phase in if phase == .active { productBytes = FoodDataLocation.size } }
    }

    private var isFailed: Bool { if case .failed = manager.state { true } else { false } }

    private var statusText: String {
        switch manager.state {
        case .notDownloaded: manager.canResume ? "Paused" : "Not downloaded"
        case .downloading: "Downloading…"
        case .verifying: "Checking…"
        case .ready: "Ready · \(ModelManager.totalSizeText)"
        case .failed(let message): message
        }
    }
}

/// Progress bar with "1.2 of 2.8 GB" and percent in board numerals.
private struct ModelProgress: View {
    let progress: Double
    let bytesDone: Int64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: progress)
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: progress)
            HStack {
                Text("\(String(format: "%.1f", Double(bytesDone) / 1_000_000_000)) of \(ModelManager.totalSizeText)")
                Spacer()
                Text("\(Int(progress * 100))%")
            }
            .font(.board(.footnote, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Downloading meal recognition model")
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}

/// "Set up meal recognition (2.8 GB, one-time)" — on the Nutrition tab and the log sheet until the
/// model is ready. Starts, follows and cancels the download in place.
struct MealRecognitionSetupCard: View {
    @Environment(AppModel.self) private var model
    private var manager: ModelManager { ModelManager.shared }

    var body: some View {
        if !manager.isReady {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "camera.viewfinder")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(model.palette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            BoardCaption("Photo logging")
                            Text("Set up meal recognition (\(ModelManager.totalSizeText), one-time)")
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(detail)
                                .font(.subheadline)
                                .foregroundStyle(isFailed ? Color.red : Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    switch manager.state {
                    case .downloading(let p):
                        ModelProgress(progress: p, bytesDone: manager.bytesDone)
                        Button("Cancel", role: .cancel) { manager.cancel() }
                            .buttonStyle(.bordered)
                    case .verifying:
                        ProgressView().frame(maxWidth: .infinity)
                    case .notDownloaded, .failed:
                        Button {
                            manager.start()
                        } label: {
                            Text(manager.canResume ? "Resume download" : isFailed ? "Try again" : "Download")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                    case .ready:
                        EmptyView()
                    }
                }
                .padding(.vertical, 6)
            }
            .themedRow(model.palette)
        }
    }

    private var isFailed: Bool { if case .failed = manager.state { true } else { false } }

    private var detail: String {
        switch manager.state {
        case .failed(let message): message
        case .verifying: "Checking the download…"
        case .downloading: "Keep Strength open on Wi-Fi until it finishes."
        default: "Recognizes food in a photo, on this iPhone. Best over Wi-Fi with Strength open."
        }
    }
}
