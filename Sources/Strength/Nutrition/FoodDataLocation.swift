import Foundation
import StrengthCore

/// Where the downloaded Open Food Facts product data lives: Application Support/FoodData/products.sqlite.
/// Absent until the one-time download in Settings (Task 9) writes it.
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
}
