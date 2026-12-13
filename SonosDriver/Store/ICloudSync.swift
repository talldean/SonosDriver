import Foundation
import UIKit

/// "Sync and backup via iCloud": one file per Sonos system in iCloud Drive › Sonos Driver that
/// every device reads, merges with what it has, and writes back. Systems stay fully separate
/// (see Household): the app only ever syncs the system it's on, with that system's file.
///
/// When it reads: when the app opens, when it comes back from the background (screen wake),
/// when the switch is turned on, when iCloud says another device changed the file, and on
/// pull to refresh, and when the app finds itself on a different Sonos system. When it writes: a couple of seconds after any change here (Channels,
/// genres, plays, presets, settings, the listening log), and when the app goes to the background.
/// Every write first reads and merges, so it never throws away another device's changes.
///
/// Needs the iCloud Documents entitlement (paid developer team). Without it, iCloud Drive
/// reports no container and the status line says so.
@MainActor
final class ICloudSync: ObservableObject {
    static let shared = ICloudSync()

    static let enabledKey = "iCloudSyncOn"

    /// On unless you turn it off (Dean, 2.33): backing up shouldn't need setting up.
    @Published var isOn: Bool = UserDefaults.standard.object(forKey: ICloudSync.enabledKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.enabledKey)
            if isOn { startWatching(); requestSync() } else { stopWatching(); status = "" }
        }
    }

    /// The line under the switch: "Last synced 9:14 AM from Dean's iPad", or what went wrong.
    @Published private(set) var status = ""

    /// True while the "iCloud Storage Is Full" popup should be up (ContentView shows it).
    @Published var showFullWarning = false

    /// iCloud just said whether it's full. Full: warn now if it hasn't warned in the last day.
    /// Has room again: forget the last warning, so the next time it fills up warns at once.
    private func noteStorage(full: Bool, now: Date = Date()) {
        let defaults = UserDefaults.standard
        guard full else { defaults.removeObject(forKey: SyncFullWarning.warnedKey); return }
        if SyncFullWarning.isDue(lastWarned: defaults.object(forKey: SyncFullWarning.warnedKey) as? Date, now: now) {
            defaults.set(now, forKey: SyncFullWarning.warnedKey)
            showFullWarning = true
        }
    }

    /// What this device has for the system in use.
    struct Local {
        var library = SyncSnapshot()
        var playLog: [PlayLogEntry] = []
        var weatherLog: [WeatherLogEntry] = []
    }

    /// Reads this device's data and takes merged data back. Set by AppModel.
    var local: () -> Local = { Local() }
    var apply: (SyncFile, _ settingsChanged: Bool) -> Void = { _, _ in }

    private var pending: Task<Void, Never>?
    private var running = false
    private var again = false
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var lastWrite: Date?

    /// Under tests sync never runs (it would touch your real iCloud Drive).
    private static var isTesting: Bool { AppInfo.isRunningTests }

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
        // Nothing to sync until the app has met a Sonos system: the file is named after it.
        let household = Household.current
        guard !household.isEmpty else { return }

        // Gather this device's data here, then do every iCloud file step off the main thread:
        // the container lookup, file coordination and conflict versions can all wait on iCloud.
        let here = local()
        let cleared = here.library.logsCleared
        let mine = SyncFile(savedAt: Date(), savedBy: Self.deviceName,
                            library: here.library, settings: SyncedSettings.local(), household: household,
                            playLog: SyncFile.mergeLogs(here.playLog, [], cleared: cleared),
                            weatherLog: SyncFile.mergeLogs(here.weatherLog, [], cleared: cleared))
        let firstSync = SyncedSettings.isFirstSync
        let outcome = await Task.detached(priority: .utility) {
            Self.exchange(mine, household: household, firstSync: firstSync)
        }.value

        // The app moved to another Sonos system while iCloud was busy: this answer belongs to
        // the old one. Drop it and sync the new system instead.
        guard Household.current == household else { again = true; return }

        switch outcome {
        case .unavailable:
            status = Messages.text(.syncUnavailable)
        case .downloading:
            status = Messages.text(.syncDownloading)
        case .failed(let message):
            status = Messages.text(.syncFailed, error: message)
        case .synced(let merged, let wrote, let iCloudFull):
            let dataChanged = merged.library != mine.library
                || merged.playLog != mine.playLog || merged.weatherLog != mine.weatherLog
            let settingsChanged = SyncedSettings.apply(merged.settings)
            if dataChanged || settingsChanged { apply(merged, settingsChanged) }
            if wrote { lastWrite = merged.savedAt }
            noteStorage(full: iCloudFull)
            status = iCloudFull ? Messages.text(.syncFull)
                : Messages.text(.syncLastSynced, time: Self.time(merged.savedAt), device: merged.savedBy)
        }
    }

    enum Outcome {
        case unavailable, downloading
        case failed(String)
        /// The merged data; wrote is true when this device saved it back to iCloud. iCloudFull
        /// is true when iCloud has refused to upload the file for lack of space: it's saved on
        /// this device, but other devices won't see it until there's room.
        case synced(SyncFile, wrote: Bool, iCloudFull: Bool)
    }

    /// Reads iCloud's copy, merges ours in, and writes the result back if it differs.
    /// Runs on a background thread.
    nonisolated static func exchange(_ mine: SyncFile, household: String, firstSync: Bool) -> Outcome {
        guard let folder = FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents") else { return .unavailable }
        let file = folder.appendingPathComponent(SyncFile.fileName(for: household))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            // Another device's copy may still be in the cloud only: ask for it and wait for the
            // live update rather than overwriting it with ours.
            if isCloudOnly(file) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                return .downloading
            }

            var remote = try read(file)
            // A file that says it's another system's never mixes in (the name should prevent it).
            if let other = remote?.household, other != household { remote = nil }
            // Two devices saved while offline: iCloud keeps both. Fold the extra copies in too.
            for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: file) ?? [] {
                if let other = try? read(version.url), other.household ?? household == household {
                    remote = remote.map { SyncFile.merge($0, other) } ?? other
                }
                version.isResolved = true
            }
            try? NSFileVersion.removeOtherVersionsOfItem(at: file)

            let merged = SyncFile.merge(mine: mine, remote: remote, firstSync: firstSync)
            if let remote, merged.sameContent(as: remote) {
                return .synced(remote, wrote: false, iCloudFull: isOverQuota(file))
            }
            var out = merged
            out.savedAt = Date()
            out.savedBy = mine.savedBy
            try write(out, to: file)
            return .synced(out, wrote: true, iCloudFull: isOverQuota(file))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Files

    // iCloud Drive › Sonos Driver is the app's iCloud folder; Info.plist NSUbiquitousContainers
    // names it "Sonos Driver" in the Files app. No container when iCloud Drive is off or not entitled.

    /// True when iCloud says it couldn't upload the file because the account is out of space.
    /// iCloud reports this a little after a save, so it shows from the next sync on.
    nonisolated private static func isOverQuota(_ file: URL) -> Bool {
        guard let error = try? file.resourceValues(forKeys: [.ubiquitousItemUploadingErrorKey]).ubiquitousItemUploadingError else { return false }
        return error.domain == NSCocoaErrorDomain && error.code == NSUbiquitousFileNotUploadedDueToQuotaError
    }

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
        q.predicate = NSPredicate(format: "%K BEGINSWITH %@", NSMetadataItemFSNameKey, SyncFile.filePrefix)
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
