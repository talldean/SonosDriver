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
            if isOn { startWatching(); announceFirstLoad(); requestSync() } else { stopWatching(); status = ""; isLoadingFromICloud = false }
        }
    }

    /// The line under the switch: "Last synced 9:14 AM from Dean's iPad", or what went wrong.
    @Published private(set) var status = ""

    /// True while a device's first sync is bringing its data down from iCloud: a new install
    /// or the launch after Reset App, when iCloud already has a file for this Sonos system
    /// (Dean, 2.54). The main screen shows "Loading data from iCloud…" while it's true.
    @Published private(set) var isLoadingFromICloud = false {
        didSet { if isLoadingFromICloud, !oldValue { bannerShownAt = .now } }
    }
    /// The banner stays up at least this long, so it can be read when iCloud answers at once.
    private static let shortestBanner: Duration = .milliseconds(1500)
    /// If the speakers are never found there's nothing to load into, so the banner gives up.
    private static let longestWaitForSpeakers: Duration = .seconds(45)
    private var bannerShownAt = ContinuousClock.now

    /// At launch, before the speakers are even found: if this device has never synced and
    /// iCloud already holds a sync file, put the banner up now (Dean, 2.58: it should show as
    /// soon as the app sees there's a file to load, not after the loading is done). The first
    /// sync takes it down.
    private func announceFirstLoad() {
        guard SyncedSettings.isFirstSync, !isLoadingFromICloud else { return }
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { Self.hasAnyCloudFile() }.value
            guard let self, found, self.isOn, SyncedSettings.isFirstSync else { return }
            self.isLoadingFromICloud = true
            try? await Task.sleep(for: Self.longestWaitForSpeakers)
            if Household.current.isEmpty { self.isLoadingFromICloud = false }
        }
    }

    /// What the last sync did, in plain words, for Settings › Diagnostics.
    private(set) var lastRunNote = "hasn't run since the app opened"

    /// The lines for Settings › Diagnostics.
    var diagnostics: String {
        let system = Household.current
        return [
            "iCloud sync: \(isOn ? "on" : "off")" + (status.isEmpty ? "" : " · \(status)"),
            "iCloud file: " + (system.isEmpty ? "none yet (no Sonos system seen)" : SyncFile.fileName(for: system)),
            "Last sync: \(lastRunNote)",
        ].joined(separator: "\n")
    }

    /// How many devices the last sync found in the file (this one included). Per device, not synced.
    static let deviceCountKey = "iCloudSync.deviceCount"

    /// True when sync is on and the file shows more than one device: a clear here reaches the
    /// others too (Settings › Privacy and Data says so; Dean, 2.60).
    var reachesOtherDevices: Bool {
        isOn && UserDefaults.standard.integer(forKey: Self.deviceCountKey) > 1
    }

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
    /// A steady trickle of changes can't put it off forever: it runs within `longestDelay`
    /// of the first request.
    func requestSync(after delay: Duration = .seconds(2)) {
        guard isOn, !Self.isTesting else { return }
        let now = ContinuousClock.now
        let firstAsked = pendingSince ?? now
        pendingSince = firstAsked
        let wait = max(.zero, min(delay, Self.longestDelay - (now - firstAsked)))
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.pendingSince = nil
            await self?.syncNow()
        }
    }

    private static let longestDelay: Duration = .seconds(10)
    private var pendingSince: ContinuousClock.Instant?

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
        var mine = SyncFile(savedAt: Date(), savedBy: Self.deviceName,
                            library: here.library, settings: SyncedSettings.local(), household: household,
                            playLog: SyncFile.mergeLogs(here.playLog, [], cleared: cleared),
                            weatherLog: SyncFile.mergeLogs(here.weatherLog, [], cleared: cleared))
        // This device signs the file, so each device can tell how many sync it (2.60).
        let deviceID = DeviceInfo.id
        if !deviceID.isEmpty { mine.devices = [deviceID: Date()] }
        let firstSync = SyncedSettings.isFirstSync
        // A first sync with a file already in iCloud: say so while it loads.
        if firstSync, !isLoadingFromICloud {
            isLoadingFromICloud = await Task.detached(priority: .utility) { Self.hasCloudFile(household: household) }.value
        }
        let outcome = await Task.detached(priority: .utility) {
            Self.exchange(mine, household: household, firstSync: firstSync)
        }.value

        // The app moved to another Sonos system while iCloud was busy: this answer belongs to
        // the old one. Drop it and sync the new system instead.
        guard Household.current == household else { isLoadingFromICloud = false; again = true; return }

        // The banner comes down once the data is in (or iCloud can't give it). While the file
        // is still downloading it stays up; the next sync, when iCloud has it, takes it down.
        defer {
            if isLoadingFromICloud, !outcome.isDownloading {
                let shown = ContinuousClock.now - bannerShownAt
                Task { [weak self] in
                    if shown < Self.shortestBanner { try? await Task.sleep(for: Self.shortestBanner - shown) }
                    self?.isLoadingFromICloud = false
                }
            }
        }

        let stamp = Self.time(Date()) + (firstSync ? " · first sync on this device" : "")
        switch outcome {
        case .unavailable: lastRunNote = "\(stamp) · no iCloud container (iCloud Drive off, or not signed in)"
        case .downloading: lastRunNote = "\(stamp) · the file is in iCloud but not downloaded yet"
        case .failed(let message): lastRunNote = "\(stamp) · failed: \(message)"
        case .synced(let merged, let wrote, let iCloudFull):
            lastRunNote = "\(stamp) · \(mine.library.listens.count) Channels here, \(merged.library.listens.count) after merging"
                + " · \(wrote ? "saved to iCloud" : "iCloud already matched")"
                + " · file last saved by \(merged.savedBy) · \(merged.activeDevices()) device(s) syncing" + (iCloudFull ? " · iCloud storage full" : "")
        }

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
            UserDefaults.standard.set(merged.activeDevices(), forKey: Self.deviceCountKey)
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

        var isDownloading: Bool { if case .downloading = self { return true } else { return false } }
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
            if let remote, merged.sameContent(as: remote), !SyncFile.needsDeviceStamp(mine: mine, remote: remote) {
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

    /// True when iCloud already holds a sync file for this Sonos system, downloaded or not.
    nonisolated static func hasCloudFile(household: String) -> Bool {
        guard let folder = FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents") else { return false }
        let file = folder.appendingPathComponent(SyncFile.fileName(for: household))
        return FileManager.default.fileExists(atPath: file.path) || isCloudOnly(file)
    }

    /// True when iCloud holds a sync file for any Sonos system. Used at launch, before the app
    /// knows which system it's on.
    nonisolated static func hasAnyCloudFile() -> Bool {
        guard let folder = FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        // A file still in the cloud can be listed as ".Name.json.icloud" on older systems.
        return names.contains { $0.hasPrefix(SyncFile.filePrefix) || $0.hasPrefix("." + SyncFile.filePrefix) }
    }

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
        if isOn { startWatching(); announceFirstLoad() }
    }

    // MARK: Text

    static var deviceName: String { UIDevice.current.name }

    nonisolated static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}
