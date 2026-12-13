import Foundation

/// What iCloud sync sends and receives: the channels, plus when each one last changed and
/// which ones were removed, so two devices can be merged without losing edits or bringing
/// deleted channels back.
struct SyncSnapshot: Codable, Equatable {
    var listens: [Listen] = []
    /// Channel id → when it last changed on any device.
    var modified: [String: Date] = [:]
    /// Channel id → when it was removed. Kept a while so other devices learn about it.
    var removed: [String: Date] = [:]
    /// The last "Clear Play History": plays before this are dropped everywhere.
    var historyCleared: Date?
    /// The last "Clear All History and Logs": listening and weather log lines before this are
    /// dropped everywhere. Optional so files written before the logs synced still load.
    var logsCleared: Date?
}

/// This device's change record for the library, kept next to library.json: one per Sonos
/// system, named like the library ("sync.json" for the first system, "sync-ID.json" for others).
/// LibraryStore updates it on every save by comparing the old and new channels.
enum SyncLedger {
    static var fileURL: URL { URL.documentsDirectory.appendingPathComponent(Household.fileName("sync")) }

    struct State: Codable, Equatable {
        var modified: [String: Date] = [:]
        var removed: [String: Date] = [:]
        var historyCleared: Date?
        var logsCleared: Date?
    }

    static func load() -> State {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return State() }
        return state
    }

    static func save(_ state: State) {
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// Notes what changed between two versions of the library.
    static func record(from old: [Listen], to new: [Listen], now: Date = Date()) {
        let before = load()
        let after = recording(before, from: old, to: new, now: now)
        if after != before { save(after) }   // nothing changed: nothing written (2.75)
    }

    static func recording(_ state: State, from old: [Listen], to new: [Listen], now: Date) -> State {
        var state = state
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Set(new.map(\.id))
        for listen in new where before[listen.id] != listen {
            state.modified[listen.id] = now
            state.removed[listen.id] = nil
        }
        for id in before.keys where !after.contains(id) {
            state.removed[id] = now
            state.modified[id] = nil
        }
        return state
    }

    static func noteHistoryCleared(now: Date = Date()) {
        var state = load()
        state.historyCleared = now
        save(state)
    }

    /// "Clear All History and Logs" was used on the system in use.
    static func noteLogsCleared(now: Date = Date()) {
        var state = load()
        state.logsCleared = now
        save(state)
    }
}

/// Merging two devices' libraries.
enum SyncMerge {
    /// How long a removal is remembered. A device offline for longer may bring a channel back.
    static let removalMemory: TimeInterval = 90 * 24 * 3600

    /// For each channel the most recently changed copy wins, play history is joined, and a
    /// channel removed after its last change stays removed. The order follows `a`, then any
    /// channels only `b` has.
    static func merge(_ a: SyncSnapshot, _ b: SyncSnapshot, now: Date = Date()) -> SyncSnapshot {
        var result = SyncSnapshot()
        result.historyCleared = [a.historyCleared, b.historyCleared].compactMap { $0 }.max()
        result.logsCleared = [a.logsCleared, b.logsCleared].compactMap { $0 }.max()
        result.removed = a.removed.merging(b.removed) { max($0, $1) }
            .filter { now.timeIntervalSince($0.value) < removalMemory }

        let fromA = Dictionary(a.listens.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let fromB = Dictionary(b.listens.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        var order = a.listens.map(\.id)
        for listen in b.listens where fromA[listen.id] == nil { order.append(listen.id) }
        var seen = Set<String>()

        for id in order where seen.insert(id).inserted {
            let changedA = a.modified[id] ?? .distantPast
            let changedB = b.modified[id] ?? .distantPast
            var winner: Listen
            switch (fromA[id], fromB[id]) {
            case let (x?, y?): winner = changedB > changedA ? y : x
            case let (x?, nil): winner = x
            case let (nil, y?): winner = y
            default: continue
            }
            let changed = max(changedA, changedB)
            if let gone = result.removed[id], gone >= changed { continue }

            var plays = Set((fromA[id]?.plays ?? []) + (fromB[id]?.plays ?? []))
            var started = [fromA[id]?.lastStarted, fromB[id]?.lastStarted].compactMap { $0 }.max()
            if let cleared = result.historyCleared {
                plays = plays.filter { $0 > cleared }
                if let s = started, s <= cleared { started = nil }
            }
            winner.plays = Array(plays.sorted().suffix(200))
            winner.lastStarted = started
            result.listens.append(winner)
            if changed > .distantPast { result.modified[id] = changed }
            result.removed[id] = nil
        }
        return result
    }
}
