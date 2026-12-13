import Foundation

/// An alarm kept on the Sonos system itself (2.22). The speakers start it on their own, so it
/// fires with the phone off or away. These are the same alarms the Sonos app shows and edits.
struct SonosAlarm: Identifiable, Equatable {
    /// What an alarm plays when no Channel is picked.
    static let chimeURI = "x-rincon-buzzer:0"

    var id = ""                      // the system's ID; empty for one not saved yet
    var startTime = "07:00:00"       // the speaker's local time
    var duration = "01:00:00"        // how long it plays
    var recurrence = "DAILY"         // DAILY, ONCE, WEEKDAYS, WEEKENDS, or ON_ and day digits (0 = Sunday)
    var isOn = true
    var roomUUID = ""                // the speaker it starts on (RINCON_…)
    var programURI = SonosAlarm.chimeURI
    var programMetaData = ""
    var playMode = "NORMAL"
    var volume = 20
    var includeLinkedZones = false   // also the speakers grouped with it when it fires

    var isNew: Bool { id.isEmpty }
    var isChime: Bool { programURI.hasPrefix("x-rincon-buzzer:") }

    // MARK: Days

    /// The days it repeats on, 0 = Sunday … 6 = Saturday. Empty = once.
    var days: Set<Int> {
        get { Self.days(of: recurrence) }
        set { recurrence = Self.recurrence(for: newValue) }
    }

    static func days(of recurrence: String) -> Set<Int> {
        switch recurrence {
        case "DAILY": return Set(0...6)
        case "WEEKDAYS": return Set(1...5)
        case "WEEKENDS": return [0, 6]
        case "ONCE": return []
        default:
            guard recurrence.hasPrefix("ON_") else { return [] }
            return Set(recurrence.dropFirst(3).compactMap { $0.wholeNumberValue }.filter { (0...6).contains($0) })
        }
    }

    static func recurrence(for days: Set<Int>) -> String {
        let days = days.filter { (0...6).contains($0) }
        if days.isEmpty { return "ONCE" }
        if days.count == 7 { return "DAILY" }
        if days == Set(1...5) { return "WEEKDAYS" }
        if days == [0, 6] { return "WEEKENDS" }
        return "ON_" + days.sorted().map(String.init).joined()
    }

    static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// "Every day", "Weekdays", "Weekends", "Once", or "Mon, Wed, Fri".
    static func daysText(_ days: Set<Int>) -> String {
        switch recurrence(for: days) {
        case "DAILY": return "Every day"
        case "WEEKDAYS": return "Weekdays"
        case "WEEKENDS": return "Weekends"
        case "ONCE": return "Once"
        default: return days.sorted().map { dayNames[$0] }.joined(separator: ", ")
        }
    }

    // MARK: Times

    /// 07:30:00 → 450.
    var minutesAfterMidnight: Int {
        get { Self.seconds(startTime) / 60 }
        set { startTime = Self.clock(seconds: ((newValue % 1440) + 1440) % 1440 * 60) }
    }

    var durationMinutes: Int {
        get { Self.seconds(duration) / 60 }
        set { duration = Self.clock(seconds: max(1, newValue) * 60) }
    }

    static func seconds(_ clock: String) -> Int {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 else { return 0 }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    static func clock(seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }

    // MARK: To and from the speakers

    /// What CreateAlarm wants, in its order. UpdateAlarm takes the same after the ID.
    var arguments: [(String, String)] {
        [("StartLocalTime", startTime), ("Duration", duration), ("Recurrence", recurrence),
         ("Enabled", isOn ? "1" : "0"), ("RoomUUID", roomUUID),
         ("ProgramURI", programURI), ("ProgramMetaData", programMetaData),
         ("PlayMode", playMode), ("Volume", String(min(100, max(0, volume)))),
         ("IncludeLinkedZones", includeLinkedZones ? "1" : "0")]
    }

    /// The system's alarms from ListAlarms' CurrentAlarmList, earliest in the day first.
    static func parse(_ xml: String) -> [SonosAlarm] {
        AlarmListParser.parse(xml).sorted { ($0.startTime, $0.id) < ($1.startTime, $1.id) }
    }
}

/// Reads `<Alarms><Alarm ID="1" StartTime="07:00:00" … /></Alarms>`.
final class AlarmListParser: NSObject, XMLParserDelegate {
    private var alarms: [SonosAlarm] = []

    static func parse(_ xml: String) -> [SonosAlarm] {
        let reader = AlarmListParser()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = reader
        parser.parse()
        return reader.alarms
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard elementName == "Alarm", let id = attributeDict["ID"], !id.isEmpty else { return }
        var alarm = SonosAlarm()
        alarm.id = id
        alarm.startTime = attributeDict["StartTime"] ?? attributeDict["StartLocalTime"] ?? alarm.startTime
        alarm.duration = attributeDict["Duration"] ?? alarm.duration
        alarm.recurrence = attributeDict["Recurrence"] ?? alarm.recurrence
        alarm.isOn = attributeDict["Enabled"] == "1"
        alarm.roomUUID = attributeDict["RoomUUID"] ?? ""
        alarm.programURI = attributeDict["ProgramURI"] ?? alarm.programURI
        alarm.programMetaData = attributeDict["ProgramMetaData"] ?? ""
        alarm.playMode = attributeDict["PlayMode"] ?? alarm.playMode
        alarm.volume = Int(attributeDict["Volume"] ?? "") ?? alarm.volume
        alarm.includeLinkedZones = attributeDict["IncludeLinkedZones"] == "1"
        alarms.append(alarm)
    }
}

extension SonosController {
    /// Every alarm on the system. Any speaker can answer for all of them.
    static func alarms(via host: String) async throws -> [SonosAlarm] {
        let reply = try await SOAPClient(host: host).call(.alarmClock, "ListAlarms")
        return SonosAlarm.parse(reply["CurrentAlarmList"] ?? "")
    }

    /// Saves a new alarm or changes one that's there.
    static func save(_ alarm: SonosAlarm, via host: String) async throws {
        let client = SOAPClient(host: host)
        if alarm.isNew {
            try await client.call(.alarmClock, "CreateAlarm", alarm.arguments)
        } else {
            try await client.call(.alarmClock, "UpdateAlarm", [("ID", alarm.id)] + alarm.arguments)
        }
    }

    static func delete(_ alarm: SonosAlarm, via host: String) async throws {
        try await SOAPClient(host: host).call(.alarmClock, "DestroyAlarm", [("ID", alarm.id)])
    }
}
