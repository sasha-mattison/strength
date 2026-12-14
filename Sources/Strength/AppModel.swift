import Foundation
import Observation
import StrengthCore
import SwiftUI
import UserNotifications

@Observable @MainActor
final class AppModel {
    let db: AppDatabase
    /// Bumped after every write; views reload with `.task(id: model.revision)`.
    private(set) var revision = 0
    var errorMessage: String?

    /// The session currently shown full-screen in the Workout tab.
    var activeSessionId: Int64?

    // MARK: Settings (persisted in UserDefaults)

    var unit: WeightUnit { didSet { defaults.set(unit.rawValue, forKey: "unit") } }
    var theme: ThemePreset { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    var accent: AccentChoice { didSet { defaults.set(accent.rawValue, forKey: "accent") } }
    var appearance: AppearanceChoice { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var fontSize: FontSizeChoice { didSet { defaults.set(fontSize.rawValue, forKey: "fontSize") } }
    /// Save exercise/set/superset changes back to the day's template when a workout is finished.
    var autoUpdateTemplate: Bool { didSet { defaults.set(autoUpdateTemplate, forKey: "autoUpdateTemplate") } }

    // MARK: Rest timer

    var restEndsAt: Date?
    var restTotal: Int = 0

    private let defaults = UserDefaults.standard

    init(db: AppDatabase) {
        self.db = db
        unit = WeightUnit(rawValue: defaults.string(forKey: "unit") ?? "") ?? .lb
        theme = ThemePreset(rawValue: defaults.string(forKey: "theme") ?? "") ?? .standard
        accent = AccentChoice(rawValue: defaults.string(forKey: "accent") ?? "") ?? .blue
        appearance = AppearanceChoice(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        fontSize = FontSizeChoice(rawValue: defaults.string(forKey: "fontSize") ?? "") ?? .system
        autoUpdateTemplate = defaults.bool(forKey: "autoUpdateTemplate")
    }

    var palette: Palette { theme.palette(accent: accent.color) }

    func bump() { revision += 1 }

    /// Runs a database write, reports failures, and refreshes views.
    @discardableResult
    func perform<T>(_ work: () throws -> T) -> T? {
        do {
            let result = try work()
            bump()
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// A write that doesn't refresh views (typing into a set field).
    func performQuietly(_ work: () throws -> Void) {
        do { try work() } catch { errorMessage = error.localizedDescription }
    }

    /// Runs a read, reporting failures.
    func read<T>(_ work: () throws -> T) -> T? {
        do { return try work() } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: Rest timer

    /// Ask early (at workout start) so the prompt doesn't interrupt the first rest period.
    func requestNotificationPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    func startRest(seconds: Int) {
        // No rest for this exercise: still clear the previous exercise's timer.
        guard seconds > 0 else { stopRest(); return }
        restTotal = seconds
        restEndsAt = Date.now.addingTimeInterval(TimeInterval(seconds))
        scheduleRestNotification()
    }

    func adjustRest(by seconds: Int) {
        guard let end = restEndsAt else { return }
        let newEnd = end.addingTimeInterval(TimeInterval(seconds))
        if newEnd <= .now { stopRest(); return }
        restEndsAt = newEnd
        restTotal = max(restTotal + seconds, 1)
        scheduleRestNotification()
    }

    func stopRest() {
        restEndsAt = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest"])
    }

    private func scheduleRestNotification() {
        guard let end = restEndsAt else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["rest"])
        let interval = end.timeIntervalSinceNow
        guard interval > 1 else { return }
        Task {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Rest over"
            content.body = "Time for your next set."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "rest", content: content, trigger: trigger))
        }
    }

    // MARK: Units

    /// Converts a stored value into the display unit.
    func display(_ weight: Double, from unit: WeightUnit) -> Double {
        unit.convert(weight, to: self.unit)
    }

    func format(_ weight: Double, from unit: WeightUnit, withUnit: Bool = false) -> String {
        let value = Fmt.weight(display(weight, from: unit))
        return withUnit ? "\(value) \(self.unit.rawValue)" : value
    }

    func formatSet(_ set: SetEntry) -> String {
        "\(format(set.weight, from: set.unit))×\(set.reps)"
    }
}

/// Shows rest notifications even while the app is in the foreground.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
