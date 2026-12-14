import StrengthCore
import SwiftUI
import UserNotifications

@main
struct StrengthApp: App {
    @State private var model: AppModel?
    @State private var startupError: String?
    private let notificationDelegate = NotificationDelegate()

    init() {
        UNUserNotificationCenter.current().delegate = notificationDelegate
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let model {
                    RootView().environment(model)
                } else if let startupError {
                    ContentUnavailableView("Database error", systemImage: "exclamationmark.triangle", description: Text(startupError))
                } else {
                    ProgressView("Loading…")
                }
            }
            .task {
                guard model == nil else { return }
                do {
                    model = AppModel(db: try AppDatabase.onDisk())
                } catch {
                    startupError = error.localizedDescription
                }
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = 0
    @State private var epochs = [0, 0, 0]

    var body: some View {
        TabView(selection: $tab) {
            WorkoutTab()
                .modifier(TabEntrance(epoch: epochs[0]))
                .environment(\.revealEpoch, epochs[0])
                .tabItem { Label("Workout", systemImage: "figure.strengthtraining.traditional") }
                .tag(0)
            HistoryTab()
                .modifier(TabEntrance(epoch: epochs[1]))
                .environment(\.revealEpoch, epochs[1])
                .tabItem { Label("History", systemImage: "chart.bar.xaxis") }
                .tag(1)
            TemplatesTab()
                .modifier(TabEntrance(epoch: epochs[2]))
                .environment(\.revealEpoch, epochs[2])
                .tabItem { Label("Templates", systemImage: "list.bullet.rectangle") }
                .tag(2)
        }
        .onChange(of: tab) { _, new in epochs[new] += 1 }
        .sensoryFeedback(.selection, trigger: tab)
        .appChrome(model)
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

private struct FontSizeModifier: ViewModifier {
    let size: DynamicTypeSize?
    func body(content: Content) -> some View {
        if let size { content.dynamicTypeSize(size) } else { content }
    }
}

extension View {
    /// Model, accent, color scheme and font size. Apply to the root and to every sheet.
    func appChrome(_ model: AppModel) -> some View {
        environment(model)
            .tint(model.palette.accent)
            .preferredColorScheme(model.palette.scheme ?? model.appearance.scheme)
            .modifier(FontSizeModifier(size: model.fontSize.size))
    }
}

/// Gear button that opens Settings; placed in each tab's toolbar.
struct SettingsButton: View {
    @Environment(AppModel.self) private var model
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel("Settings")
            .sheet(isPresented: $showing) { SettingsView().appChrome(model) }
    }
}
