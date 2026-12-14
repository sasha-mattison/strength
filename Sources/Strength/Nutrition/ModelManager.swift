import Foundation
import Observation
import StrengthCore
import UIKit

/// One file of the meal-recognition model, pinned to a Hugging Face commit and checked by SHA-256.
struct ModelAsset: Sendable, Equatable {
    let name: String
    let url: URL
    let sha256: String
    let bytes: Int64
}

/// Downloads the on-device meal-recognition model (Qwen2.5-VL-3B + vision projector) once, into
/// Application Support/Models, excluded from backup.
///
/// Uses a background `URLSession`, so iOS can keep transferring while the app is suspended; the
/// app delegate hands over `handleEventsForBackgroundURLSession`. Failed or cancelled transfers
/// keep their resume data on disk and pick up where they stopped. Each file is verified against
/// its checksum before it gets its final name, so a file under its final name is a good one.
///
/// The Open Food Facts product data is not downloaded here: it comes over USB
/// (scripts/install-food-data.sh); see `FoodDataLocation`.
@MainActor
@Observable
final class ModelManager {
    enum State: Equatable {
        case notDownloaded
        case downloading(progress: Double)
        case verifying
        case ready
        case failed(String)
    }

    static let shared = ModelManager()

    /// Values from docs/superpowers/specs/2026-12-13-vlm-spike-results.md (ggml-org commit 5037fcf).
    nonisolated static let assets: [ModelAsset] = [
        ModelAsset(
            name: "Qwen2.5-VL-3B-Instruct-Q4_K_M.gguf",
            url: URL(string: "https://huggingface.co/ggml-org/Qwen2.5-VL-3B-Instruct-GGUF/resolve/5037fcf163dd95d1e41d1974465f0898ed108ca2/Qwen2.5-VL-3B-Instruct-Q4_K_M.gguf")!,
            sha256: "d02fe9b69ad8cadbbd228e387667af66612c44bed29ffc8eb1e7caf9ac486c12",
            bytes: 1_929_901_056),
        ModelAsset(
            name: "mmproj-Qwen2.5-VL-3B-Instruct-Q8_0.gguf",
            url: URL(string: "https://huggingface.co/ggml-org/Qwen2.5-VL-3B-Instruct-GGUF/resolve/5037fcf163dd95d1e41d1974465f0898ed108ca2/mmproj-Qwen2.5-VL-3B-Instruct-Q8_0.gguf")!,
            sha256: "980c9b2f78c04e6cff93d277ada09e768394f112d75db3b4e9dea8a69f9fb904",
            bytes: 844_757_728),
    ]

    static var totalBytes: Int64 { assets.reduce(0) { $0 + $1.bytes } }

    /// "2.8 GB" (decimal, as iOS Settings shows storage).
    static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    static var totalSizeText: String { gigabytes(totalBytes) }

    static let corruptedMessage = "Download was corrupted. Tap to retry."

    private(set) var state: State = .notDownloaded
    /// Bytes on disk so far (finished files plus the transfer in progress), for "1.2 of 2.8 GB".
    private(set) var bytesDone: Int64 = 0
    /// A stopped transfer can pick up where it left off.
    private(set) var canResume = false

    var isReady: Bool { state == .ready }
    var modelURL: URL? { isReady ? Self.fileURL(Self.assets[0]) : nil }
    var projectorURL: URL? { isReady ? Self.fileURL(Self.assets[1]) : nil }
    /// Anything to delete: finished files, a staged file or resume data. Cached by `refreshFiles()`
    /// so views never touch the disk in `body`.
    private(set) var hasFiles = false

    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private let sessionDelegate = ModelSessionDelegate()
    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var lastPublished = Date.distantPast
    /// True until `getAllTasks` has reported what the system is still transferring from an earlier
    /// launch. `start()` waits for it (see `pendingStart`), so it never creates a duplicate task.
    @ObservationIgnored private var reattaching = true
    @ObservationIgnored private var pendingStart = false
    /// From `handleEventsForBackgroundURLSession`; called once the session has delivered everything.
    @ObservationIgnored var backgroundCompletion: (() -> Void)?

    nonisolated static var sessionIdentifier: String { "\(Bundle.main.bundleIdentifier ?? "com.sasha.strength").models" }

    private init() {
        Self.prepareDirectory()
        refreshFromDisk()
        sessionDelegate.manager = self
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        session = URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
        // A transfer started before the app was relaunched keeps running in the system; adopt it.
        session.getAllTasks { tasks in
            let running = tasks.compactMap { $0 as? URLSessionDownloadTask }.first { $0.state == .running || $0.state == .suspended }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.reattached(running) }
            }
        }
    }

    private func reattached(_ running: URLSessionDownloadTask?) {
        reattaching = false
        let wantsStart = pendingStart
        pendingStart = false
        if let running, task == nil, state != .ready {
            task = running
            stopping = false
            state = .downloading(progress: progress(for: running.taskDescription, written: running.countOfBytesReceived))
            return
        }
        guard task == nil, state != .ready, state != .verifying else { return }
        // A file fully downloaded before the app quit (or was relaunched for it) but not yet verified.
        if let next = Self.assets.first(where: { !Self.isInstalled($0) }), Self.size(Self.stagedURL(next)) == next.bytes {
            verify(next)
        } else if wantsStart {
            start()
        }
    }

    // MARK: Files

    nonisolated static var directory: URL { URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory) }
    nonisolated static func fileURL(_ a: ModelAsset) -> URL { directory.appending(path: a.name, directoryHint: .notDirectory) }
    /// Downloaded but not yet verified.
    nonisolated static func stagedURL(_ a: ModelAsset) -> URL { directory.appending(path: a.name + ".download", directoryHint: .notDirectory) }
    nonisolated static func resumeURL(_ a: ModelAsset) -> URL { directory.appending(path: a.name + ".resume", directoryHint: .notDirectory) }

    private static func prepareDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        excludeFromBackup(directory)
    }

    nonisolated static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = url
        try? url.setResourceValues(values)
    }

    nonisolated private static func size(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? NSNumber)?.int64Value
    }

    private static func isInstalled(_ a: ModelAsset) -> Bool { size(fileURL(a)) == a.bytes }

    private var installedBytes: Int64 { Self.assets.filter(Self.isInstalled).reduce(0) { $0 + $1.bytes } }

    private func refreshFromDisk() {
        refreshFiles()
        bytesDone = installedBytes
        if Self.assets.allSatisfy(Self.isInstalled) { state = .ready }
    }

    /// Recomputes `canResume` and `hasFiles` from what is on disk.
    private func refreshFiles() {
        let fm = FileManager.default
        func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path(percentEncoded: false)) }
        canResume = Self.assets.contains { exists(Self.resumeURL($0)) }
        hasFiles = Self.assets.contains { a in [Self.fileURL(a), Self.stagedURL(a), Self.resumeURL(a)].contains(where: exists) }
    }

    // MARK: Actions

    func start() {
        if reattaching {
            pendingStart = true
            return
        }
        switch state {
        case .downloading, .verifying, .ready: return
        case .notDownloaded, .failed: break
        }
        guard let next = Self.assets.first(where: { !Self.isInstalled($0) }) else {
            state = .ready
            return
        }
        // A file that finished downloading but wasn't verified (app quit meanwhile): verify it now.
        if Self.size(Self.stagedURL(next)) == next.bytes {
            verify(next)
            return
        }
        let needed = Self.assets.filter { !Self.isInstalled($0) }.reduce(0) { $0 + $1.bytes }
        let required = Int64(Double(needed) * 1.1)
        if let free = try? Self.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free < required {
            state = .failed("Needs \(Self.gigabytes(required)) free")
            return
        }
        let new: URLSessionDownloadTask
        if let data = try? Data(contentsOf: Self.resumeURL(next)) {
            new = session.downloadTask(withResumeData: data)
        } else {
            new = session.downloadTask(with: next.url)
        }
        new.taskDescription = next.name
        task = new
        stopping = false
        state = .downloading(progress: progress(for: next.name, written: 0))
        new.resume()
    }

    /// Stops the transfer and keeps what was downloaded, so Download resumes it.
    func cancel() {
        guard let task else { return }
        stopping = true
        let asset = asset(named: task.taskDescription)
        task.cancel { data in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let data, let asset { self.saveResumeData(data, for: asset) }
                    self.finishStop()
                }
            }
        }
    }

    /// Removes every model file, partial download and resume point.
    func delete() {
        stopping = true
        task?.cancel()
        task = nil
        for a in Self.assets {
            for url in [Self.fileURL(a), Self.stagedURL(a), Self.resumeURL(a)] { try? FileManager.default.removeItem(at: url) }
        }
        refreshFiles()
        bytesDone = 0
        state = .notDownloaded
    }

    private func finishStop() {
        task = nil
        refreshFiles()
        bytesDone = installedBytes
        if state != .ready { state = .notDownloaded }
    }

    // MARK: Session events (main actor)

    private func asset(named name: String?) -> ModelAsset? { Self.assets.first { $0.name == name } }

    private func progress(for name: String?, written: Int64) -> Double {
        let current = asset(named: name)
        let done = Self.assets.filter { $0 != current && Self.isInstalled($0) }.reduce(0) { $0 + $1.bytes }
        bytesDone = done + max(written, 0)
        return min(Double(bytesDone) / Double(Self.totalBytes), 1)
    }

    fileprivate func wrote(task: URLSessionDownloadTask, total: Int64) {
        guard task === self.task, !stopping else { return }
        // Publishing every callback would redraw many times a second; a few updates a second is plenty.
        guard Date.now.timeIntervalSince(lastPublished) > 0.25 else { return }
        lastPublished = .now
        state = .downloading(progress: progress(for: task.taskDescription, written: total))
    }

    /// The file is already moved to its staged location (see the delegate).
    /// Accepts the current task, or (with no current task) one that the system finished for an
    /// earlier launch; anything else is a stray and is ignored.
    fileprivate func finished(task: URLSessionDownloadTask, staged: Bool, httpStatus: Int?) {
        guard let asset = asset(named: task.taskDescription), !stopping else { return }
        if let current = self.task {
            guard task === current else { return }
        } else if state == .verifying || state == .ready {
            return
        }
        self.task = nil
        try? FileManager.default.removeItem(at: Self.resumeURL(asset))
        refreshFiles()
        guard staged else {
            state = .failed(httpStatus.map { "Download failed (HTTP \($0)). Tap to retry." } ?? "Download failed. Tap to retry.")
            return
        }
        verify(asset)
    }

    fileprivate func failed(task: URLSessionTask, error: Error) {
        if stopping { return }   // cancel() saves its own resume data; delete() wants none
        guard task === self.task || self.task == nil else { return }
        if let asset = asset(named: task.taskDescription),
           let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            saveResumeData(data, for: asset)
        }
        self.task = nil
        refreshFiles()
        let reason = (error as NSError).code == NSURLErrorNotConnectedToInternet ? "No connection" : error.localizedDescription
        state = .failed("Download stopped: \(reason). Tap to resume.")
    }

    fileprivate func sessionDidFinishEvents() {
        backgroundCompletion?()
        backgroundCompletion = nil
    }

    private func saveResumeData(_ data: Data, for asset: ModelAsset) {
        try? data.write(to: Self.resumeURL(asset), options: .atomic)
        Self.excludeFromBackup(Self.resumeURL(asset))
        refreshFiles()
    }

    private func verify(_ asset: ModelAsset) {
        state = .verifying
        let staged = Self.stagedURL(asset)
        // Hashing 1.9 GB takes seconds; keep running if this happens during a background wake-up,
        // until the next file's transfer has been handed to the session.
        let app = UIApplication.shared
        let background = app.beginBackgroundTask(withName: "Verify model download")
        Task {
            defer { if background != .invalid { app.endBackgroundTask(background) } }
            let ok = await Task.detached(priority: .userInitiated) {
                Self.size(staged) == asset.bytes && (try? sha256(of: staged)) == asset.sha256
            }.value
            guard state == .verifying else { return }   // deleted meanwhile
            let fm = FileManager.default
            if ok {
                try? fm.removeItem(at: Self.fileURL(asset))
                do {
                    try fm.moveItem(at: staged, to: Self.fileURL(asset))
                } catch {
                    state = .failed("Couldn't save the model: \(error.localizedDescription)")
                    return
                }
                Self.excludeFromBackup(Self.fileURL(asset))
                refreshFromDisk()
                if state != .ready {
                    state = .notDownloaded
                    start()   // next file
                }
            } else {
                try? fm.removeItem(at: staged)
                refreshFiles()
                bytesDone = installedBytes
                state = .failed(Self.corruptedMessage)
            }
        }
    }
}

/// Background-session callbacks arrive on the session's queue; everything is forwarded to the
/// main actor in order (DispatchQueue.main keeps FIFO, so "finished" always lands before "completed").
private final class ModelSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: ModelManager?

    private func onMain(_ body: @escaping @MainActor (ModelManager) -> Void) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let manager = self?.manager else { return }
                body(manager)
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onMain { $0.wrote(task: downloadTask, total: totalBytesWritten) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temporary file is deleted when this returns, so move it now, synchronously.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
        var staged = false
        if let name = downloadTask.taskDescription, let asset = ModelManager.assets.first(where: { $0.name == name }),
           status == nil || status == 200 || status == 206 {
            let dest = ModelManager.stagedURL(asset)
            let fm = FileManager.default
            try? fm.createDirectory(at: ModelManager.directory, withIntermediateDirectories: true)
            try? fm.removeItem(at: dest)
            staged = (try? fm.moveItem(at: location, to: dest)) != nil
            if staged { ModelManager.excludeFromBackup(dest) }
        }
        onMain { $0.finished(task: downloadTask, staged: staged, httpStatus: status) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        onMain { $0.failed(task: task, error: error) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        onMain { $0.sessionDidFinishEvents() }
    }
}

/// Hands background-session wake-ups to the model download, and creates it at launch so a
/// transfer that ran while the app was gone is picked up again.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        _ = ModelManager.shared
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == ModelManager.sessionIdentifier else { completionHandler(); return }
        ModelManager.shared.backgroundCompletion = completionHandler
    }
}
