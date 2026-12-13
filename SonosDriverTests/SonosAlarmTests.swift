import XCTest
@testable import SonosDriver

/// Alarms (2.22): reading the speakers' alarm list, the days an alarm repeats on, and what is
/// sent back to save one.
final class SonosAlarmTests: XCTestCase {
    private let list = """
    <Alarms>\
    <Alarm ID="12" StartTime="07:30:00" Duration="01:00:00" Recurrence="WEEKDAYS" Enabled="1" RoomUUID="RINCON_AAA01400" \
    ProgramURI="x-sonosapi-stream:s1234?sid=254&amp;flags=8224&amp;sn=0" \
    ProgramMetaData="&lt;DIDL-Lite xmlns:dc=&quot;http://purl.org/dc/elements/1.1/&quot; xmlns=&quot;urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/&quot;&gt;&lt;item id=&quot;x&quot; parentID=&quot;y&quot;&gt;&lt;dc:title&gt;KEXP&lt;/dc:title&gt;&lt;/item&gt;&lt;/DIDL-Lite&gt;" \
    PlayMode="SHUFFLE" Volume="18" IncludeLinkedZones="1"/>\
    <Alarm ID="3" StartTime="06:00:00" Duration="00:30:00" Recurrence="ON_035" Enabled="0" RoomUUID="RINCON_BBB01400" \
    ProgramURI="x-rincon-buzzer:0" ProgramMetaData="" PlayMode="NORMAL" Volume="25" IncludeLinkedZones="0"/>\
    </Alarms>
    """

    func testReadsTheSpeakersAlarmListEarliestFirst() {
        let alarms = SonosAlarm.parse(list)
        XCTAssertEqual(alarms.map(\.id), ["3", "12"])
        let chime = alarms[0], kexp = alarms[1]
        XCTAssertTrue(chime.isChime)
        XCTAssertFalse(chime.isOn)
        XCTAssertEqual(chime.days, [0, 3, 5])
        XCTAssertEqual(chime.durationMinutes, 30)
        XCTAssertEqual(kexp.minutesAfterMidnight, 450)
        XCTAssertTrue(kexp.isOn)
        XCTAssertEqual(kexp.roomUUID, "RINCON_AAA01400")
        XCTAssertEqual(kexp.programURI, "x-sonosapi-stream:s1234?sid=254&flags=8224&sn=0")
        XCTAssertEqual(DIDLParser.parse(kexp.programMetaData).first?.title, "KEXP")
        XCTAssertEqual(kexp.playMode, "SHUFFLE")
        XCTAssertEqual(kexp.volume, 18)
        XCTAssertTrue(kexp.includeLinkedZones)
    }

    func testAnEmptyOrBrokenListIsNoAlarms() {
        XCTAssertTrue(SonosAlarm.parse("").isEmpty)
        XCTAssertTrue(SonosAlarm.parse("<Alarms></Alarms>").isEmpty)
        XCTAssertTrue(SonosAlarm.parse("not xml").isEmpty)
    }

    func testDaysToAndFromTheSpeakersWords() {
        XCTAssertEqual(SonosAlarm.recurrence(for: Set(0...6)), "DAILY")
        XCTAssertEqual(SonosAlarm.recurrence(for: Set(1...5)), "WEEKDAYS")
        XCTAssertEqual(SonosAlarm.recurrence(for: [0, 6]), "WEEKENDS")
        XCTAssertEqual(SonosAlarm.recurrence(for: []), "ONCE")
        XCTAssertEqual(SonosAlarm.recurrence(for: [5, 1, 3]), "ON_135")
        XCTAssertEqual(SonosAlarm.days(of: "DAILY"), Set(0...6))
        XCTAssertEqual(SonosAlarm.days(of: "WEEKENDS"), [0, 6])
        XCTAssertEqual(SonosAlarm.days(of: "ON_246"), [2, 4, 6])
        XCTAssertEqual(SonosAlarm.days(of: "ONCE"), [])
        XCTAssertEqual(SonosAlarm.days(of: "SOMETHING_NEW"), [])
    }

    func testDaysInWords() {
        XCTAssertEqual(SonosAlarm.daysText(Set(0...6)), "Every day")
        XCTAssertEqual(SonosAlarm.daysText(Set(1...5)), "Weekdays")
        XCTAssertEqual(SonosAlarm.daysText([0, 6]), "Weekends")
        XCTAssertEqual(SonosAlarm.daysText([]), "Once")
        XCTAssertEqual(SonosAlarm.daysText([5, 1, 3]), "Mon, Wed, Fri")
    }

    func testTimesRoundTrip() {
        var alarm = SonosAlarm()
        alarm.minutesAfterMidnight = 6 * 60 + 5
        XCTAssertEqual(alarm.startTime, "06:05:00")
        alarm.minutesAfterMidnight = 24 * 60 + 15   // wraps past midnight
        XCTAssertEqual(alarm.startTime, "00:15:00")
        alarm.durationMinutes = 90
        XCTAssertEqual(alarm.duration, "01:30:00")
        XCTAssertEqual(alarm.durationMinutes, 90)
        XCTAssertEqual(AlarmText.length(90), "1 hour 30 minutes")
        XCTAssertEqual(AlarmText.length(15), "15 minutes")
        XCTAssertEqual(AlarmText.length(120), "2 hours")
    }

    func testWhatIsSentToSaveAnAlarm() {
        var alarm = SonosAlarm()
        alarm.roomUUID = "RINCON_AAA01400"
        alarm.days = [1, 2, 3, 4, 5]
        alarm.volume = 140   // never above 100
        let sent = alarm.arguments
        XCTAssertEqual(sent.map(\.0), ["StartLocalTime", "Duration", "Recurrence", "Enabled", "RoomUUID",
                                       "ProgramURI", "ProgramMetaData", "PlayMode", "Volume", "IncludeLinkedZones"])
        XCTAssertEqual(sent.map(\.1), ["07:00:00", "01:00:00", "WEEKDAYS", "1", "RINCON_AAA01400",
                                       "x-rincon-buzzer:0", "", "NORMAL", "100", "0"])
        XCTAssertTrue(alarm.isNew)
    }
}
