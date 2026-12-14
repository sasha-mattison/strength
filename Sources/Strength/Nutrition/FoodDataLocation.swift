import Foundation
import StrengthCore

/// Where the Open Food Facts product data lives: Application Support/FoodData/products.sqlite.
/// The app never downloads it: scripts/install-food-data.sh builds it on a computer and copies it
/// into the app's container over USB (as products.sqlite.part, then renamed).
@MainActor
enum FoodDataLocation {
    static var url: URL {
        URL.applicationSupportDirectory.appending(path: "FoodData/products.sqlite", directoryHint: .notDirectory)
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    private static var cached: ProductStore?

    /// The product data opened once (read-only), or nil when it isn't installed or won't open.
    static func products() -> ProductStore? {
        if let cached { return cached }
        guard isInstalled else { return nil }
        cached = try? ProductStore(url: url)
        return cached
    }

    /// Call after replacing or deleting the file so the next lookup reopens it.
    static func reset() { cached = nil }

    /// File size in bytes, nil when not installed.
    static var size: Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? NSNumber)?.int64Value
    }

    /// On launch and whenever the app becomes active: a copy pushed over USB may have replaced the
    /// file, so drop the cached store, and keep the file and its folder out of iCloud backup.
    static func refresh() {
        guard isInstalled else { return }
        reset()
        ModelManager.excludeFromBackup(url)
        ModelManager.excludeFromBackup(url.deletingLastPathComponent())
    }
}
