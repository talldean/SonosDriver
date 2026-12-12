import Foundation
import UIKit

/// "Sync and backup via iCloud": one file in iCloud Drive › Sonos Driver that every device
/// reads, merges with what it has, and writes back.
///
/// When it reads: when the app opens, when it comes back from the background (screen wake),
/// when the switch is turned on, when iCloud says another device changed the file, and on
/// pull to refresh. When it writes: a couple of seconds after any change here (Channels,
/// genres, plays, presets, settings), and when the app goes to the background.
/// Every write first reads and merges, so it never throws away another device's changes.
///
/// Needs the iCloud Documents entitlement (paid developer team). Without it, iCloud Drive
/// reports no container and the status line says so.
@MainActor
final class ICloudSync: ObservableObject {
    static let shared = ICloudSync()

    static let enabledKey = "iCloudSyncOn"

    @Published var isOn: Bool = UserDefaults.standard.bool(forKey: ICloudSync.enabledKey) {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.enabledKey)
            if isOn { startWatching(); requestSync() } else { stopWatching(); status = "" }
        }
    }

    /// The line under the switch: "Last synced 9:14 AM from Dean's iPad", or what went wrong.
    @Published private(set) var status = ""

    /// Reads this device's data and takes merged data back. Set by AppModel.
    var local: () -> SyncSnapshot = { SyncSnapshot() }
    var apply: (SyncSnapshot, _ settingsChanged: Bool) -> Void = { _, _ in }

    private var pending: Task<Void, Never>?
    private var running = false
    private var again = false
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var lastWrite: Date?

    /// Under tests sync never runs (it would touch your real iCloud Drive).
    static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    // MARK: When to sync

    /// Sync soon, folding a burst of changes (a slider drag, an import) into one write.
    func requestSync(after delay: Duration = .seconds(2)) {
        guard isOn, !Self.isTesting else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// Sync right away (app opening, waking, pull to refresh).
    func syncNow() async {
        guard isOn, !Self.isTesting else { return }
        if running { again = true; return }
        running = true
        defer { running = false }
        repeat {
            again = false
            await runOnce()
        } while again
    }

    // MARK: One sync

    private func runOnce() async {
        // Gather this device's data here, then do every iCloud file step off the main thread:
        // the container lookup, file coordination and conflict versions can all wait on iCloud.
        let mine = SyncFile(savedAt: Date(), savedBy: Self.deviceName,
                            library: local(), settings: SyncedSettings.local())
        let outcome = await Task.detached(priority: .utility) { Self.exchange(mine) }.value

        switch outcome {
        case .unavailable:
            status = "iCloud Drive isn't available. Turn it on in the Settings app under your name › iCloud."
        case .downloading:
            status = "Downloading from iCloud…"
        case .failed(let message):
            status = "Couldn't sync: \(message)"
        case .synced(let merged, let wrote):
            let libraryChanged = merged.library != mine.library
            let settingsChanged = SyncedSettings.apply(merged.settings)
            if libraryChanged || settingsChanged { apply(merged.library, settingsChanged) }
            if wrote { lastWrite = merged.savedAt }
            status = "Last synced \(Self.time(merged.savedAt)) from \(merged.savedBy)"
        }
    }

    enum Outcome {
        case unavailable, downloading
        case failed(String)
        /// The merged data; wrote is true when this device saved it back to iCloud.
        case synced(SyncFile, wrote: Bool)
    }

    /// Reads iCloud's copy, merges ours in, and writes the result back if it differs.
    /// Runs on a background thread.
    nonisolated static func exchange(_ mine: SyncFile) -> Outcome {
        guard let folder = FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents") else { return .unavailable }
        let file = folder.appendingPathComponent(SyncFile.fileName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            // Another device's copy may still be in the cloud only: ask for it and wait for the
            // live update rather than overwriting it with ours.
            if isCloudOnly(file) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                return .downloading
            }

            var remote = try read(file)
            // Two devices saved while offline: iCloud keeps both. Fold the extra copies in too.
            for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: file) ?? [] {
                if let other = try? read(version.url) {
                    remote = remote.map { merge($0, other) } ?? other
                }
                version.isResolved = true
            }
            try? NSFileVersion.removeOtherVersionsOfItem(at: file)

            let merged = remote.map { merge(mine, $0) } ?? mine
            if let remote, merged.sameContent(as: remote) {
                return .synced(remote, wrote: false)
            }
            var out = merged
            out.savedAt = Date()
            out.savedBy = mine.savedBy
            try write(out, to: file)
            return .synced(out, wrote: true)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Both devices' data together: newest change wins per Channel and per setting, plays
    /// are joined, and removals stick (SyncMerge).
    nonisolated static func merge(_ a: SyncFile, _ b: SyncFile) -> SyncFile {
        let newer = a.savedAt >= b.savedAt ? a : b
        return SyncFile(savedAt: newer.savedAt, savedBy: newer.savedBy,
                        library: SyncMerge.merge(a.library, b.library),
                        settings: SyncedSettings.merge(a.settings, b.settings))
    }

    // MARK: Files

    // iCloud Drive › Sonos Driver is the app's iCloud folder; Info.plist NSUbiquitousContainers
    // names it "Sonos Driver" in the Files app. No container when iCloud Drive is off or not entitled.

    nonisolated private static func isCloudOnly(_ file: URL) -> Bool {
        guard let values = try? file.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true else { return false }
        return values.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// Reads through a file coordinator, so iCloud isn't writing it at the same moment.
    /// nil when there's no file yet.
    nonisolated private static func read(_ file: URL) throws -> SyncFile? {
        var result: Result<SyncFile?, Error> = .success(nil)
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordinationError) { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            result = Result<SyncFile?, Error> { try SyncFile.decode(Data(contentsOf: url)) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    nonisolated private static func write(_ sync: SyncFile, to file: URL) throws {
        let data = try sync.encoded()
        var result: Result<Void, Error> = .success(())
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { url in
            result = Result { try data.write(to: url, options: .atomic) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    // MARK: Live updates from other devices

    private func startWatching() {
        guard query == nil, !Self.isTesting else { return }
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        q.predicate = NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, SyncFile.fileName)
        for name in [Notification.Name.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: q, queue: .main) { _ in
                Task { @MainActor in ICloudSync.shared.fileChangedElsewhere() }
            })
        }
        q.start()
        query = q
    }

    private func stopWatching() {
        query?.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        query = nil
    }

    private func fileChangedElsewhere() {
        // Our own write shows up here too; skip it.
        if let lastWrite, Date().timeIntervalSince(lastWrite) < 3 { return }
        requestSync(after: .milliseconds(500))
    }

    /// Call once at launch.
    func start() {
        guard !Self.isTesting else { return }
        if isOn { startWatching() }
    }

    // MARK: Text

    static var deviceName: String { UIDevice.current.name }

    nonisolated static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}
