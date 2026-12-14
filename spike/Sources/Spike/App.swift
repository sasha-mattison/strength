import Charts
import Foundation
import GRDB
import Observation
import SwiftUI
import UserNotifications

// Spike: verifies GRDB, @Observable, Swift Charts and local notifications under xtool.

struct LoggedSet: Codable, FetchableRecord, PersistableRecord, Identifiable {
    var id: Int64?
    var weight: Double
    var reps: Int
    var date: Date

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

@Observable @MainActor
final class SpikeModel {
    var sets: [LoggedSet] = []
    var dbStatus = "…"
    var notifStatus = "not tested"
    private var db: DatabaseQueue?

    init() {
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let queue = try DatabaseQueue(path: dir.appendingPathComponent("spike.sqlite").path)
            var migrator = DatabaseMigrator()
            migrator.registerMigration("v1") { db in
                try db.create(table: "loggedSet") { t in
                    t.autoIncrementedPrimaryKey("id")
                    t.column("weight", .double).notNull()
                    t.column("reps", .integer).notNull()
                    t.column("date", .datetime).notNull()
                }
            }
            try migrator.migrate(queue)
            db = queue
            try reload()
            dbStatus = "PASS — \(sets.count) rows persisted"
        } catch {
            dbStatus = "FAIL — \(error)"
        }
    }

    func reload() throws {
        sets = try db?.read { try LoggedSet.order(Column("date")).fetchAll($0) } ?? []
    }

    func addSet() {
        do {
            try db?.write { db in
                var s = LoggedSet(weight: 135 + Double(sets.count) * 5, reps: Int.random(in: 4...8), date: .now)
                try s.insert(db)
            }
            try reload()
            dbStatus = "PASS — \(sets.count) rows persisted"
        } catch {
            dbStatus = "FAIL — \(error)"
        }
    }

    func testNotification() async {
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard granted else { notifStatus = "FAIL — permission denied"; return }
            let content = UNMutableNotificationContent()
            content.title = "Rest over"
            content.body = "Spike: local notification works."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 10, repeats: false)
            try await center.add(UNNotificationRequest(identifier: "spike", content: content, trigger: trigger))
            notifStatus = "scheduled — lock phone, expect alert in 10s"
        } catch {
            notifStatus = "FAIL — \(error)"
        }
    }
}

@main struct SpikeApp: App {
    @State private var model = SpikeModel()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section("@Observable") {
                        Text("PASS if this screen updates when you add a set")
                    }
                    Section("GRDB") {
                        Text(model.dbStatus)
                        Button("Add set") { model.addSet() }
                        Text("Kill & reopen the app: count should remain.").font(.footnote)
                    }
                    Section("Swift Charts") {
                        Chart(model.sets) { s in
                            LineMark(x: .value("Date", s.date), y: .value("Weight", s.weight))
                            PointMark(x: .value("Date", s.date), y: .value("Weight", s.weight))
                        }
                        .frame(height: 180)
                    }
                    Section("Local notification") {
                        Text(model.notifStatus)
                        Button("Schedule in 10s") { Task { await model.testNotification() } }
                    }
                }
                .navigationTitle("Strength spike")
            }
        }
    }
}
