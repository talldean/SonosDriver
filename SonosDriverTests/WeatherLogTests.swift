import XCTest
@testable import SonosDriver

/// The weather log (2.01): reading the two services' replies, one line per listening line,
/// a year at most, and cleared and backed up alongside the listening log.
final class WeatherLogTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private var reading: WeatherReading {
        WeatherReading(place: "Pittsburgh, Pennsylvania", latitude: 40.4, longitude: -80.0, observedAt: t0,
                       temperatureF: 28.4, rainInches: 0, snowInches: 0.12, windMph: 9.5, gustMph: 21,
                       cloudCoverPercent: 100, isDaytime: true, sunWattsPerSquareMeter: 85)
    }

    func testRoughLocationIsRoundedToATenthOfADegree() throws {
        let reply = #"{"ip":"203.0.113.9","success":true,"city":"Pittsburgh","region":"Pennsylvania","latitude":40.4406248,"longitude":-79.9958864}"#
        let location = try XCTUnwrap(WeatherService.parseLocation(Data(reply.utf8)))
        XCTAssertEqual(location.place, "Pittsburgh, Pennsylvania")
        XCTAssertEqual(location.latitude, 40.4, accuracy: 0.0001)
        XCTAssertEqual(location.longitude, -80.0, accuracy: 0.0001)
        XCTAssertNil(WeatherService.parseLocation(Data(#"{"success":false,"message":"Reserved range"}"#.utf8)))
        XCTAssertNil(WeatherService.parseLocation(Data("not json".utf8)))
    }

    func testWeatherReplyBecomesAReading() throws {
        let reply = """
        {"latitude":40.4,"longitude":-80.0,"current_units":{"temperature_2m":"°F"},
         "current":{"time":1800000000,"interval":900,"temperature_2m":28.4,"rain":0.01,"showers":0.02,"snowfall":0.12,
                    "wind_speed_10m":9.5,"wind_gusts_10m":21.0,"cloud_cover":100,"is_day":1,"shortwave_radiation":85.0}}
        """
        let reading = try XCTUnwrap(WeatherService.parseWeather(Data(reply.utf8)))
        XCTAssertEqual(reading.observedAt, t0)
        XCTAssertEqual(reading.temperatureF, 28.4)
        XCTAssertEqual(reading.rainInches ?? -1, 0.03, accuracy: 0.0001, "steady rain plus showers")
        XCTAssertEqual(reading.snowInches, 0.12)
        XCTAssertEqual(reading.windMph, 9.5)
        XCTAssertEqual(reading.gustMph, 21)
        XCTAssertEqual(reading.cloudCoverPercent, 100)
        XCTAssertEqual(reading.isDaytime, true)
        XCTAssertEqual(reading.luxEstimate, 10_200)
        XCTAssertNil(WeatherService.parseWeather(Data(#"{"error":true,"reason":"bad"}"#.utf8)))
    }

    func testLuxEstimate() {
        XCTAssertEqual(WeatherService.lux(fromSun: 1000), 120_000, "full sun")
        XCTAssertEqual(WeatherService.lux(fromSun: 0), 0, "night")
    }

    func testTheRequestAsksInDeansUnitsAndSendsOnlyRoundedCoordinates() {
        let url = WeatherService.weatherURL(for: .init(place: "Pittsburgh", latitude: 40.4, longitude: -80.0))
        XCTAssertTrue(url.hasPrefix("https://api.open-meteo.com/v1/forecast?latitude=40.4&longitude=-80.0&"))
        for part in ["temperature_unit=fahrenheit", "wind_speed_unit=mph", "precipitation_unit=inch", "snowfall", "shortwave_radiation"] {
            XCTAssertTrue(url.contains(part), part)
        }
        XCTAssertFalse(url.contains("Pittsburgh"))
    }

    func testOneWeatherLinePerListeningLineWithItsTimestamp() {
        var log = WeatherLog(fileURL: nil)
        let play = UUID()
        log.add(playID: play, at: t0, reading: reading, now: t0)
        log.add(playID: play, at: t0, reading: reading, now: t0)
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertEqual(log.entries[0].playID, play)
        XCTAssertEqual(log.entries[0].at, t0)
        XCTAssertEqual(log.entries[0].snowInches, 0.12)
        XCTAssertEqual(log.entries[0].luxEstimate, 10_200)
        XCTAssertNil(log.entries[0].note)
    }

    func testNoWeatherStillWritesTheLine() {
        var log = WeatherLog(fileURL: nil)
        log.add(playID: UUID(), at: t0, reading: nil, note: "no weather: the weather service didn't answer", now: t0)
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertNil(log.entries[0].temperatureF)
        XCTAssertEqual(log.entries[0].note, "no weather: the weather service didn't answer")
    }

    func testKeptAYearAndCleared() {
        var log = WeatherLog(fileURL: nil)
        log.add(playID: UUID(), at: t0, reading: reading, now: t0)
        let later = t0.addingTimeInterval(366 * 24 * 3600)
        log.add(playID: UUID(), at: later, reading: reading, now: later)
        XCTAssertEqual(log.entries.map(\.at), [later])
        log.clear()
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testBackupMergeAddsOnlyNewLines() {
        var other = WeatherLog(fileURL: nil)
        other.add(playID: UUID(), at: t0, reading: reading, now: t0)
        other.add(playID: UUID(), at: t0.addingTimeInterval(100), reading: reading, now: t0)
        var log = WeatherLog(fileURL: nil)
        log.merge([other.entries[0]], now: t0)
        XCTAssertEqual(log.merge(other.entries, now: t0), 1)
        XCTAssertEqual(log.entries.count, 2)
    }

    func testSavedLogComesBackAndExports() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("weatherlog-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var log = WeatherLog(fileURL: url, now: t0)
        log.add(playID: UUID(), at: t0, reading: reading, now: t0)
        let again = WeatherLog(fileURL: url, now: t0)
        XCTAssertEqual(again.entries, log.entries)
        let lines = again.csv.components(separatedBy: "\n")
        XCTAssertTrue(lines[0].hasPrefix("Started,Play ID,Place,Temperature F,Rain Inches (15 min),Snow Inches (15 min),Wind MPH"))
        XCTAssertTrue(lines[1].contains("\"Pittsburgh, Pennsylvania\",28.4,0,0.12,9.5,21,100,yes,85,10200,"), lines[1])
    }

    func testCoordinatesAreNeverKept() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("weatherlog-coords-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var log = WeatherLog(fileURL: url, now: t0)
        log.add(playID: UUID(), at: t0, reading: reading, now: t0)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("latitude") || text.contains("longitude") || text.contains("40.4"), text)
        XCTAssertTrue(text.contains("Pittsburgh"))
        XCTAssertFalse(log.csv.contains("40.4"))
    }

    func testOldLinesLoseTheirCoordinatesOnLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("weatherlog-old-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let play = UUID()
        let old = #"[{"id":"\#(UUID().uuidString)","playID":"\#(play.uuidString)","at":\#(t0.timeIntervalSinceReferenceDate),"place":"Pittsburgh, Pennsylvania","latitude":40.4,"longitude":-80,"temperatureF":28.4}]"#
        try Data(old.utf8).write(to: url)
        let log = WeatherLog(fileURL: url, now: t0)
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertEqual(log.entries[0].playID, play)
        XCTAssertEqual(log.entries[0].place, "Pittsburgh, Pennsylvania")
        XCTAssertEqual(log.entries[0].temperatureF, 28.4)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("latitude") || text.contains("longitude"), text)
    }
}
