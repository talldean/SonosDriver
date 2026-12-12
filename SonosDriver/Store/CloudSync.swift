import CloudKit
import Foundation

/// Automatic iCloud sync (needs the paid team's iCloud entitlement).
/// - Channels and play history: one CloudKit record in your private database, merged with
///   SyncMerge so edits on two devices both survive and removals stick.
/// - Presets, volume caps and Settings toggles: iCloud key-value storage (SettingsSync).
/// Backup to Files stays as the manual fallback.
@MainActor
final class CloudSync: ObservableObject {
    static let shared = CloudSync()

    static let containerID = "iCloud.com.talldean.SonosDriver"
    static let enabledKey = "iCloudSyncEnabled"

    @Published private(set) var status = "Not synced yet"
    @Published private(set) var lastSynced: Date?
    private var running = false

    /// Built with the iCloud entitlement (Info.plist SDCloudSync), not under tests, and on in Settings.
    static var isAvailable: Bool {
        Bundle.main.object(forInfoDictionaryKey: "SDCloudSync") as? Bool == true
            && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    private lazy var database = CKContainer(identifier: Self.containerID).privateCloudDatabase
    private let recordID = CKRecord.ID(recordName: "library")

    /// Fetches iCloud's library, merges it with this device's, takes the result here and
    /// sends it back if iCloud's copy was missing anything. Safe to call often.
    /// - local: this device's current library (read after the download, so it's fresh).
    /// - apply: takes the merged library on this device when it differs.
    func sync(local: () -> SyncSnapshot, apply: (SyncSnapshot) -> Void) async {
        guard Self.isAvailable else { status = "Needs a build signed for iCloud"; return }
        guard Self.isEnabled else { status = "Off"; return }
        guard !running else { return }
        running = true
        defer { running = false }

        do {
            guard try await CKContainer(identifier: Self.containerID).accountStatus() == .available else {
                status = "Sign in to iCloud in the Settings app to sync"
                return
            }
            for _ in 0..<3 {
                let record = try await fetchRecord()
                let remote = record.flatMap(Self.snapshot(in:))
                let mine = local()
                let merged = remote.map { SyncMerge.merge(mine, $0) } ?? mine
                if merged != mine { apply(merged) }
                if merged == remote { break }
                if try await save(merged, over: record) { break }
                // Another device saved first: go round again and merge with theirs.
            }
            SettingsSync.shared.sync()
            lastSynced = Date()
            status = "Up to date"
        } catch {
            status = "Couldn't sync: \(error.localizedDescription)"
        }
    }

    private func fetchRecord() async throws -> CKRecord? {
        do {
            return try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    /// Saves the library. False when another device changed the record since it was read.
    private func save(_ snapshot: SyncSnapshot, over existing: CKRecord?) async throws -> Bool {
        let record = existing ?? CKRecord(recordType: "Library", recordID: recordID)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("library-sync-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.encoder.encode(snapshot).write(to: file)
        record["snapshot"] = CKAsset(fileURL: file)
        record["channels"] = snapshot.listens.count as NSNumber
        do {
            let (saved, _) = try await database.modifyRecords(saving: [record], deleting: [],
                                                              savePolicy: .ifServerRecordUnchanged)
            if case .failure(let error)? = saved[recordID] {
                if (error as? CKError)?.code == .serverRecordChanged { return false }
                throw error
            }
            return true
        } catch let error as CKError where error.code == .serverRecordChanged {
            return false
        }
    }

    private static func snapshot(in record: CKRecord) -> SyncSnapshot? {
        guard let asset = record["snapshot"] as? CKAsset, let url = asset.fileURL,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(SyncSnapshot.self, from: data)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// Small settings through iCloud key-value storage. Each key is compared three ways (this
/// device, iCloud, and what both agreed on last time), so a change on either side wins and
/// an old value never overwrites a newer one.
@MainActor
final class SettingsSync {
    static let shared = SettingsSync()

    /// Where each synced setting lives on the device.
    static let keys: [(key: String, store: () -> UserDefaults)] = [
        (GroupPresets.key, { AppGroup.defaults }),
        (GroupPresets.maxVolumeKey, { AppGroup.defaults }),
        (GroupPresets.maxJoinVolumeKey, { AppGroup.defaults }),
        ("disabledSources", { .standard }),
        ("disabledGenres", { .standard }),
        ("removedAudibleBooks", { .standard }),
    ]

    /// Called after iCloud brings in another device's settings, so the screens catch up.
    var onChange: (() -> Void)?
    private var observing = false

    func sync() {
        let cloud = NSUbiquitousKeyValueStore.default
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                   object: cloud, queue: .main) { _ in
                Task { @MainActor in SettingsSync.shared.sync() }
            }
        }
        cloud.synchronize()
        var changedHere = false
        for (key, store) in Self.keys {
            let local = store().object(forKey: key)
            let remote = cloud.object(forKey: key)
            let agreedKey = "syncedValue." + key
            let agreed = UserDefaults.standard.object(forKey: agreedKey)
            switch Self.resolve(local: local, remote: remote, agreed: agreed) {
            case .same:
                break
            case .useLocal:
                if let local { cloud.set(local, forKey: key) } else { cloud.removeObject(forKey: key) }
            case .useRemote:
                if let remote { store().set(remote, forKey: key) } else { store().removeObject(forKey: key) }
                changedHere = true
            }
            let settled = store().object(forKey: key)
            if let settled { UserDefaults.standard.set(settled, forKey: agreedKey) } else { UserDefaults.standard.removeObject(forKey: agreedKey) }
        }
        if changedHere { onChange?() }
    }

    enum Resolution: Equatable { case same, useLocal, useRemote }

    /// Which side wins for one setting.
    nonisolated static func resolve(local: Any?, remote: Any?, agreed: Any?) -> Resolution {
        if same(local, remote) { return .same }
        if remote == nil { return .useLocal }              // iCloud doesn't have it yet
        if same(local, agreed) { return .useRemote }       // only iCloud changed
        if same(remote, agreed) { return .useLocal }       // only this device changed
        return local == nil ? .useRemote : .useLocal       // both changed: this device's newest edit wins
    }

    /// Equal settings, ignoring the order of lists that are really sets.
    nonisolated static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case (nil, _), (_, nil): return false
        case let (x as [String], y as [String]): return Set(x) == Set(y)
        case let (x as NSObject, y as NSObject): return x.isEqual(y)
        default: return false
        }
    }
}
