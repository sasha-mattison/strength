import StrengthCore
import SwiftUI
import UserNotifications

@main
struct StrengthApp: App {
    @State private var model: AppModel?
    @State private var startupError: String?
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { FoodDataLocation.refresh() }
            }
            .task {
                FoodDataLocation.refresh()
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
    @State private var epochs = [0, 0, 0, 0]
    /// Space each page keeps clear at the bottom: measured from where the floating bar really sits.
    @State private var barTop: CGFloat = 0
    @State private var pageBottom: CGFloat = 0
    private var barClearance: CGFloat {
        // Everything from the bar's top edge to the bottom of the pager, plus breathing room.
        guard barTop > 0, pageBottom > barTop else { return SwipeTabBar.height + 40 }
        return pageBottom - barTop + 16
    }

    var body: some View {
        // Paging container so tabs can be swiped; the tab bar is drawn on top as a floating glass capsule.
        ZStack(alignment: .bottom) {
            // The pager stops at the safe area; paint the theme colour behind the status bar and notch.
            (model.palette.background ?? Color(.systemGroupedBackground))
                .ignoresSafeArea()

            TabView(selection: $tab) {
                page(WorkoutTab(), index: 0)
                page(NutritionTab(), index: 1)
                page(HistoryTab(), index: 2)
                page(TemplatesTab(), index: 3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(edges: .bottom)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { pageBottom = $0 }

            SwipeTabBar(tab: $tab)
                .padding(.bottom, 2)
                .ignoresSafeArea(.keyboard)   // stays put (behind the keyboard) instead of riding on top of it
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { barTop = $0 }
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

extension RootView {
    private func page<V: View>(_ content: V, index: Int) -> some View {
        content
            .environment(\.revealEpoch, epochs[index])
            .environment(\.tabBarClearance, barClearance)
            // Keep content clear of the floating tab bar.
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: barClearance) }
            .tag(index)
    }
}

/// Floating Liquid Glass tab bar for the swipeable tabs.
struct SwipeTabBar: View {
    static let height: CGFloat = 70
    @Binding var tab: Int
    @Namespace private var selection
    @State private var scrubbing = false
    /// What the bar shows as selected; animates on its own so the pages can jump without it.
    @State private var highlight = 0
    @State private var lastSwap = Date.distantPast
    @State private var pendingSwap: Task<Void, Never>?
    private static let itemWidth: CGFloat = 80
    private static let itemSpacing: CGFloat = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let items: [(title: String, icon: String)] = [
        ("Workout", "figure.strengthtraining.traditional"),
        ("Nutrition", "fork.knife"),
        ("History", "chart.bar.xaxis"),
        ("Templates", "list.bullet.rectangle"),
    ]

    /// Bar taps and scrubs jump straight to the page (no scrolling past the ones in between);
    /// only the bar's highlight animates.
    ///
    /// Page swaps are paced: UIKit's pager asserts (crash in UINavigationBar layout) if it's asked to
    /// swap pages several times before the previous swap has laid out. The highlight moves instantly;
    /// the page follows at most every `minSwapInterval`, always landing on the latest choice.
    private func select(_ i: Int) {
        highlight = i
        let wait = Self.minSwapInterval - Date.now.timeIntervalSince(lastSwap)
        guard wait > 0 else { commit(); return }
        guard pendingSwap == nil else { return }   // already scheduled; it reads `highlight` when it fires
        pendingSwap = Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            pendingSwap = nil
            if !Task.isCancelled { commit() }
        }
    }

    private func commit() {
        guard tab != highlight else { return }
        lastSwap = .now
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { tab = highlight }
    }

    private static let minSwapInterval: TimeInterval = 0.25

    var body: some View {
        HStack(spacing: Self.itemSpacing) {
            ForEach(items.indices, id: \.self) { i in
                Button {
                    select(i)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: items[i].icon)
                            .font(.system(size: 19, weight: .medium))
                            .frame(height: 24)
                        Text(items[i].title).font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(highlight == i ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .frame(width: Self.itemWidth, height: 54)
                    .background {
                        if highlight == i {
                            Capsule()
                                .fill(Color.primary.opacity(0.1))
                                .matchedGeometryEffect(id: "selected", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(items[i].title)
                .accessibilityAddTraits(highlight == i ? [.isSelected, .isButton] : .isButton)
            }
        }
        // Press and slide along the bar to scrub between tabs; the selection follows the finger.
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !scrubbing { withAnimation(.snappy(duration: 0.2)) { scrubbing = true } }
                    let slot = Self.itemWidth + Self.itemSpacing
                    let i = min(max(Int(value.location.x / slot), 0), items.count - 1)
                    if i != highlight {
                        select(i)
                    }
                }
                .onEnded { _ in withAnimation(.snappy(duration: 0.25)) { scrubbing = false } }
        )
        .padding(4)
        .onAppear { highlight = tab }
        .modifier(FloatingGlass())
        .scaleEffect(scrubbing && !reduceMotion ? 1.04 : 1)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: highlight)
        // Finger swipes on the pages move the highlight too.
        .onChange(of: tab) { _, new in
            // Finger swipes on the pages move the highlight (unless a bar choice is still queued).
            if pendingSwap == nil { highlight = new }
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
            .environment(\.tabBarClearance, 0)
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
