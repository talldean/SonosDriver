import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// One line of the listening log: one stretch of one Channel playing in one room (Dean, 1.95).
/// A pause ends the line; playing again starts a new one.
struct PlayLogEntry: Codable, Identifiable, Equatable {
    /// Where a play was started or stopped from. Anything the app didn't do itself (the Sonos
    /// app, a speaker's buttons, and the widget, which talks to the speakers on its own) is
    /// only ever seen afterwards, so it's "Outside the app".
    enum Surface: String, Codable {
        case app = "App", widget = "Widget", lockScreen = "Lock Screen", outside = "Outside the app"
    }

    enum StopReason: String, Codable {
        case fastForward = "Fast forward"            // next or previous Channel
        case somethingElse = "Something else picked"
        case stopped = "Stopped"                     // paused or stopped
        case finished = "Finished"                   // a playlist or track ran to its end
        case error = "Error"
        case unknown = "Unknown"                     // the app wasn't looking when it ended
    }

    var id = UUID()
    var title: String
    var genre: String
    var service: String
    var kind: String                // station, playlist, other
    var startedAt: Date
    /// How long it played, in seconds. nil while it's still playing.
    var seconds: Int?
    /// How far into the current track it was when it stopped (0–100). nil for radio, for a
    /// Channel that finished, and when the speaker didn't say.
    var trackPercent: Int?
    var stopReason: StopReason?
    var startedFrom: Surface
    var stoppedFrom: Surface?
    /// True when the app wasn't running when it ended: the length is up to when the app last saw it playing.
    var endIsEstimate: Bool?

    var systemName = ""             // the Sonos system (its household ID; Sonos keeps no local name)
    var wifiName = ""               // empty until the app may read it (needs the paid account)
    var preset = ""                 // the grouping preset the speakers matched, if any
    var speakers: [String] = []     // every speaker it played on
    var room = ""                   // the group's leading speaker
    /// The device the app was on. Optional so logs written by 1.95 still load. iOS gives apps
    /// only a generic name ("iPhone") unless Apple grants the user-assigned-device-name entitlement.
    var deviceName: String?
    /// 1.97. Apple's per-app device ID (identifierForVendor): random, the same on this device
    /// until every app from this developer is deleted. The one to tell devices apart by.
    var deviceID: String?
    var deviceModel: String?        // "iPhone (iPhone18,1)"
    var localIP: String?            // the device's Wi‑Fi address at the time; changes, so not an ID

    // Bookkeeping while it's open.
    var lastSeenPlaying: Date
    var confirmed = false           // the speaker has been seen playing it
    var onLastTrack: Bool?

    var isOpen: Bool { stopReason == nil }
    var key: String { title + "|" + service }
}

/// The listening log. Kept on the phone only, for a year, never sent anywhere.
struct PlayLog {
    /// What's playing, as the log records it.
    struct Channel: Equatable {
        var title: String
        var genre: String
        var service: String
        var kind: String
        var key: String { title + "|" + service }
    }

    /// Where it's playing.
    struct Place: Equatable {
        var room: String
        var speakers: [String] = []
        var preset = ""
        var systemName = ""
        var wifiName = ""
        var deviceName = ""
        var deviceID = ""
        var deviceModel = ""
        var localIP = ""
    }

    static let keepFor: TimeInterval = 365 * 24 * 3600
    /// After the app starts or stops something, the speaker can show the old state for a few polls.
    static let settle: TimeInterval = 20
    /// Longer than this between looks means the app was asleep, so an ending is an estimate.
    static let asleepGap: TimeInterval = 30
    /// How long "the next change is from the Lock Screen" stays believable.
    static let hintLife: TimeInterval = 20

    /// One file per Sonos system, with its ID in the name (2.03).
    static var defaultURL: URL { Household.idFile("playlog") }

    private(set) var entries: [PlayLogEntry] = []
    private let fileURL: URL?
    private var quietUntil: [String: Date] = [:]
    private var hint: (surface: PlayLogEntry.Surface, until: Date)?
    private var lastSaved = Date.distantPast
    /// Lines changed since the last save. A save adds just these to the end of the file, so
    /// it costs the same on a long log as on a short one (2.91, code-health finding 6).
    private var dirty: Set<UUID> = []
    /// A whole-file rewrite failed (after a clear, say): the next save tries it again, so
    /// cleared lines can't come back at the next launch.
    private var needsRewrite = false
    /// Where each room's open line is, so a poll doesn't scan the whole log (2.93). nil after
    /// lines are removed or reordered; rebuilt on the next look.
    private var openAt: [String: Int]?
    /// started() prunes at most once an hour: a prune walks the whole log.
    private var lastPruned = Date.distantPast
    /// The newest line this log started itself (not one loaded or merged in), so the app can
    /// fetch its weather without comparing against a copy of the whole log.
    private(set) var newestStartedID: UUID?

    /// fileURL nil keeps the log in memory only (tests).
    init(fileURL: URL?, now: Date = Date()) {
        self.fileURL = fileURL
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let read = Self.read(data)
        entries = read.entries
        prune(now: now)
        // Tidy once at launch: an old one-array file, lines changed many times, or lines
        // pruned away. Afterwards the file has one line per entry again.
        if read.oldFormat || read.lines > entries.count { rewrite(now) } else { save(now) }
    }

    /// The file is one JSON entry per line; a line changed later is written again further down,
    /// and the last line for an ID wins. A torn line (the app killed mid-write) is skipped.
    /// Files from before 2.91 are one JSON array; they're read as that and rewritten once.
    static func read(_ data: Data) -> (entries: [PlayLogEntry], lines: Int, oldFormat: Bool) {
        let decoder = JSONDecoder()
        if data.first(where: { !Self.isSpace($0) }) == UInt8(ascii: "[") {
            let old = (try? decoder.decode([PlayLogEntry].self, from: data)) ?? []
            return (old, old.count, true)
        }
        var list: [PlayLogEntry] = []
        var at: [UUID: Int] = [:]
        var lines = 0
        for line in data.split(separator: UInt8(ascii: "\n")) where line.contains(where: { !Self.isSpace($0) }) {
            lines += 1
            guard let entry = try? decoder.decode(PlayLogEntry.self, from: Data(line)) else { continue }
            if let i = at[entry.id] { list[i] = entry } else { at[entry.id] = list.count; list.append(entry) }
        }
        return (list, lines, false)
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }

    init(entries: [PlayLogEntry]) {
        fileURL = nil
        self.entries = entries
    }

    // MARK: What the app did itself

    /// The app (or the Lock Screen, through the app) started a Channel. Whatever was playing
    /// in that room ends here: `replacing` says why (.fastForward for next/previous Channel).
    mutating func started(_ channel: Channel, in place: Place, from surface: PlayLogEntry.Surface,
                          replacing reason: PlayLogEntry.StopReason = .somethingElse, at now: Date = Date()) {
        if let i = openIndex(place.room) { close(i, reason, from: surface, at: now) }
        append(channel, place, from: surface, confirmed: false, at: now)
        quietUntil[place.room] = nil
        hint = nil
        if abs(now.timeIntervalSince(lastPruned)) > 3600 { prune(now: now) }
        save(now)
    }

    /// The app (or the Lock Screen) paused it, or playing it failed.
    mutating func stopped(room: String, _ reason: PlayLogEntry.StopReason, from surface: PlayLogEntry.Surface, at now: Date = Date()) {
        quietUntil[room] = now.addingTimeInterval(Self.settle)
        guard let i = openIndex(room) else { return }
        close(i, reason, from: surface, at: now)
        save(now)
    }

    /// The next change seen in this room comes from this surface (Play pressed in the app or on
    /// the Lock Screen: the speaker resumes, and the next look logs it as started from there).
    mutating func expectChange(room: String, from surface: PlayLogEntry.Surface, at now: Date = Date()) {
        hint = (surface, now.addingTimeInterval(Self.hintLife))
        quietUntil[room] = nil
    }

    // MARK: What the speaker says

    /// Called every time the app looks at a room. `channel` is nil when what's playing isn't a
    /// Channel the app knows (a queue someone filled from the Sonos app, TV sound, nothing).
    mutating func observe(_ place: Place, channel: Channel?, isPlaying: Bool, trackPercent: Int?,
                          onLastTrack: Bool, at now: Date = Date()) {
        let room = place.room
        let surface = hint.flatMap { now < $0.until ? $0.surface : nil }
        if let i = openIndex(room) {
            let same = channel?.key == entries[i].key
            if same && isPlaying {
                entries[i].lastSeenPlaying = now
                entries[i].confirmed = true
                entries[i].trackPercent = trackPercent
                entries[i].onLastTrack = onLastTrack
                dirty.insert(entries[i].id)
                if now.timeIntervalSince(lastSaved) > 60 { save(now) }
                return
            }
            // Just started by the app: the speaker may not have switched over yet.
            if !entries[i].confirmed && now < entries[i].startedAt.addingTimeInterval(Self.settle) { return }
            let reason: PlayLogEntry.StopReason
            if !same && isPlaying { reason = .somethingElse }
            else if Self.looksFinished(entries[i]) { reason = .finished }
            else { reason = .stopped }
            close(i, reason, from: surface ?? .outside, at: now)
            if surface != nil { hint = nil }
            save(now)
        }
        guard isPlaying, let channel, now >= (quietUntil[room] ?? .distantPast) else { return }
        append(channel, place, from: surface ?? .outside, confirmed: true, at: now)
        hint = nil
        save(now)
    }

    /// A playlist or track that was on its last track and nearly through it when last seen.
    static func looksFinished(_ entry: PlayLogEntry) -> Bool {
        entry.kind != "station" && entry.onLastTrack == true && (entry.trackPercent ?? 0) >= 90
    }

    // MARK: Keeping it

    /// Drops everything older than a year (Dean: "held internally for a year, not longer"), and
    /// closes lines left open for more than a day in rooms the app hasn't looked at since.
    mutating func prune(now: Date = Date()) {
        lastPruned = now
        let before = entries.count
        entries.removeAll { now.timeIntervalSince($0.startedAt) > Self.keepFor }
        if entries.count != before { openAt = nil }
        for i in entries.indices where entries[i].isOpen && now.timeIntervalSince(entries[i].lastSeenPlaying) > 24 * 3600 {
            close(i, .unknown, from: .outside, at: now)
        }
    }

    /// Adds lines from a backup that aren't here already (matched by their ID), oldest first.
    /// Lines the backup left open are closed as unknown: this phone isn't watching them.
    /// Returns how many were new.
    @discardableResult
    mutating func merge(_ others: [PlayLogEntry], now: Date = Date()) -> Int {
        let have = Set(entries.map(\.id))
        var new = others.filter { !have.contains($0.id) }
        for i in new.indices where new[i].isOpen {
            new[i].seconds = max(0, Int(new[i].lastSeenPlaying.timeIntervalSince(new[i].startedAt).rounded()))
            new[i].stopReason = .unknown
            new[i].stoppedFrom = .outside
            new[i].endIsEstimate = true
        }
        guard !new.isEmpty else {
            prune(now: now)
            save(now)
            return 0
        }
        entries = (entries + new).sorted { $0.startedAt < $1.startedAt }
        openAt = nil
        prune(now: now)
        rewrite(now)
        let added = Set(new.map(\.id))
        return entries.filter { added.contains($0.id) }.count
    }

    /// The last few lines as plain text, newest first, for Settings › Diagnostics.
    func recentLines(_ count: Int = 10) -> [String] {
        let stamp = DateFormatter()
        stamp.dateFormat = "MMM d HH:mm"
        return entries.suffix(count).reversed().map { e in
            var line = "\(stamp.string(from: e.startedAt)) · \(e.title) · \(e.genre) · \(e.service)"
            line += " · " + (e.seconds.map { "\($0)s" } ?? "still playing")
            if let percent = e.trackPercent { line += " · \(percent)% of track" }
            if let reason = e.stopReason { line += " · \(reason.rawValue)" }
            line += " · from \(e.startedFrom.rawValue)" + (e.stoppedFrom.map { " to \($0.rawValue)" } ?? "")
            if e.endIsEstimate == true { line += " (end estimated)" }
            line += " · \(e.speakers.joined(separator: ", "))" + (e.preset.isEmpty ? "" : " [\(e.preset)]")
            let device = [e.deviceModel, e.deviceID.map { String($0.prefix(8)) }, e.localIP].compactMap { $0 }.filter { !$0.isEmpty }
            if !device.isEmpty { line += " · " + device.joined(separator: " ") }
            return line
        }
    }

    mutating func clear() {
        entries = []
        openAt = nil
        rewrite(Date())
    }

    /// iCloud sync: another device used "Clear All History and Logs" at `date`, so finished
    /// lines from before then go here too. A line still playing stays.
    mutating func removeFinished(through date: Date, now: Date = Date()) {
        let before = entries.count
        entries.removeAll { !$0.isOpen && $0.startedAt <= date }
        if entries.count != before { openAt = nil; rewrite(now) }
    }

    private mutating func openIndex(_ room: String) -> Int? {
        if openAt == nil {
            var map: [String: Int] = [:]
            for (i, entry) in entries.enumerated() where entry.isOpen { map[entry.room] = i }
            openAt = map
        }
        return openAt?[room]
    }

    private mutating func append(_ channel: Channel, _ place: Place, from surface: PlayLogEntry.Surface, confirmed: Bool, at now: Date) {
        entries.append(PlayLogEntry(
            title: channel.title, genre: channel.genre, service: channel.service, kind: channel.kind,
            startedAt: now, startedFrom: surface,
            systemName: place.systemName, wifiName: place.wifiName, preset: place.preset,
            speakers: place.speakers, room: place.room,
            deviceName: place.deviceName, deviceID: place.deviceID, deviceModel: place.deviceModel,
            localIP: place.localIP, lastSeenPlaying: now, confirmed: confirmed))
        dirty.insert(entries[entries.count - 1].id)
        newestStartedID = entries[entries.count - 1].id
        openAt?[place.room] = entries.count - 1
    }

    private mutating func close(_ i: Int, _ reason: PlayLogEntry.StopReason, from surface: PlayLogEntry.Surface, at now: Date) {
        // Not looked at for a while: the app was asleep, so it ended some time after the last look.
        let asleep = entries[i].confirmed && now.timeIntervalSince(entries[i].lastSeenPlaying) > Self.asleepGap
        let end = asleep ? entries[i].lastSeenPlaying : now
        entries[i].seconds = entries[i].confirmed || reason != .error ? max(0, Int(end.timeIntervalSince(entries[i].startedAt).rounded())) : 0
        if !entries[i].confirmed { entries[i].seconds = min(entries[i].seconds ?? 0, Int(Self.settle)) }
        entries[i].stopReason = asleep && surface == .outside && reason == .stopped ? .unknown : reason
        entries[i].stoppedFrom = surface
        if asleep { entries[i].endIsEstimate = true }
        if entries[i].stopReason == .finished || entries[i].kind == "station" { entries[i].trackPercent = nil }
        entries[i].onLastTrack = nil
        dirty.insert(entries[i].id)
        if openAt?[entries[i].room] == i { openAt?[entries[i].room] = nil }
    }

    /// Adds the changed lines to the end of the file, on the spot (no rewrite of the rest).
    /// Lines pruned away stay in the file until the next launch tidies it.
    private mutating func save(_ now: Date) {
        lastSaved = now
        guard let fileURL else { dirty = []; return }
        if needsRewrite { rewrite(now); return }
        guard !dirty.isEmpty else { return }
        // Changed lines are nearly always the newest, so look from the end and stop early.
        var changed: [PlayLogEntry] = []
        for entry in entries.reversed() where dirty.contains(entry.id) {
            changed.append(entry)
            if changed.count == dirty.count { break }
        }
        changed.reverse()
        guard let data = Self.lines(changed) else { return }
        if Self.append(data, to: fileURL) { dirty = [] }
    }

    /// Writes the whole file again, one line per entry: at the launch tidy, a merge that added
    /// lines, a clear, and a clear from another device.
    private mutating func rewrite(_ now: Date) {
        lastSaved = now
        guard let fileURL else { dirty = []; return }
        guard let data = Self.lines(entries) else { needsRewrite = true; return }
        let ok = (try? data.write(to: fileURL, options: .atomic)) != nil
        needsRewrite = !ok
        if ok { dirty = [] }
    }

    /// One JSON object per line. JSONEncoder (not pretty-printed) never puts a raw newline
    /// inside one: newlines in text are escaped.
    private static func lines(_ list: [PlayLogEntry]) -> Data? {
        let encoder = JSONEncoder()
        var data = Data()
        for entry in list {
            guard let line = try? encoder.encode(entry) else { return nil }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        return data
    }

    private static func append(_ data: Data, to url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              let handle = try? FileHandle(forUpdating: url) else {
            return (try? data.write(to: url, options: .atomic)) != nil
        }
        defer { try? handle.close() }
        do {
            var out = data
            // A line torn by a kill mid-write has no newline after it: start on a fresh line,
            // so only the torn line is lost and not this one too.
            let end = try handle.seekToEnd()
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                if try handle.read(upToCount: 1) != Data([UInt8(ascii: "\n")]) { out.insert(UInt8(ascii: "\n"), at: 0) }
                try handle.seekToEnd()
            }
            try handle.write(contentsOf: out)
            return true
        } catch {
            return false
        }
    }

    // MARK: Export

    /// The whole log as a spreadsheet (CSV), newest first.
    var csv: String {
        let stamp = ISO8601DateFormatter()
        stamp.timeZone = .current
        func cell(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = ["Started,Channel,Genre,Service,Seconds Played,Track Percent,Stop Reason,Started From,Stopped From,System Name,Wifi Name,Optional Preset,Speaker List,Machine Name,Device ID,Device Model,Local IP,End Estimated"]
        for e in entries.reversed() {
            lines.append([
                cell(stamp.string(from: e.startedAt)), cell(e.title), cell(e.genre), cell(e.service),
                e.seconds.map(String.init) ?? "", e.trackPercent.map(String.init) ?? "",
                cell(e.stopReason?.rawValue ?? "Still playing"), cell(e.startedFrom.rawValue), cell(e.stoppedFrom?.rawValue ?? ""),
                cell(e.systemName), cell(e.wifiName), cell(e.preset), cell(e.speakers.joined(separator: "; ")),
                cell(e.deviceName ?? ""), cell(e.deviceID ?? ""), cell(e.deviceModel ?? ""), cell(e.localIP ?? ""),
                e.endIsEstimate == true ? "yes" : "",
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}

extension NowPlaying {
    /// "0:03:25" → 205.
    static func seconds(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":").map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// How far through a track: nil when there's no length (radio) or the speaker didn't say.
    static func percent(position: String, duration: String) -> Int? {
        guard let at = seconds(position), let length = seconds(duration), length > 0 else { return nil }
        return min(100, max(0, Int((Double(at) / Double(length) * 100).rounded())))
    }
}

/// The log as a .csv file for the share sheet; written only when it's actually shared.
struct PlayLogFile: Transferable {
    let log: PlayLog
    var system = Household.current

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.log.csv.utf8) }
            .suggestedFileName { "Sonos Driver Listening Log\($0.system.isEmpty ? "" : " " + Household.safe($0.system)).csv" }
    }
}
