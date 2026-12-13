import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// One line of the weather log: the weather outside when a listening-log line was written
/// (Dean, 2.01). Groundwork for Suggestions. Same timestamp and ID as the listening line.
struct WeatherLogEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    /// The listening-log line this goes with, and its start time.
    var playID: UUID
    var at: Date
    /// Roughly where: the city the internet connection appears to come from. No coordinates:
    /// they're used to ask for the weather and never kept (Dean, 2.96). Lines from before 2.96
    /// had latitude and longitude; decoding drops them and the load rewrites the file.
    var place: String?
    /// The time the weather reading is for (the weather service updates every 15 minutes).
    var observedAt: Date?
    var temperatureF: Double?
    /// Rain and snow that fell in the reading's 15 minutes, in inches. 0 = not raining / snowing.
    var rainInches: Double?
    var snowInches: Double?
    var windMph: Double?
    var gustMph: Double?
    var cloudCoverPercent: Int?
    var isDaytime: Bool?
    /// Sunlight reaching the ground, in watts per square meter, and the outdoor light level
    /// estimated from it. An estimate: the weather service has no light meter.
    var sunWattsPerSquareMeter: Double?
    var luxEstimate: Int?
    /// Why there's no reading, when there isn't one ("no weather: …").
    var note: String?
}

/// The weather at one moment, before it's tied to a listening line.
struct WeatherReading: Equatable {
    var place = ""
    var latitude = 0.0
    var longitude = 0.0
    var observedAt: Date?
    var temperatureF: Double?
    var rainInches: Double?
    var snowInches: Double?
    var windMph: Double?
    var gustMph: Double?
    var cloudCoverPercent: Int?
    var isDaytime: Bool?
    var sunWattsPerSquareMeter: Double?

    var luxEstimate: Int? { sunWattsPerSquareMeter.map(WeatherService.lux(fromSun:)) }
}

/// The weather log. On the phone only, a year at most, cleared with the listening log.
struct WeatherLog {
    /// One file per Sonos system, with its ID in the name (2.03).
    static var defaultURL: URL { Household.idFile("weatherlog") }

    private(set) var entries: [WeatherLogEntry] = []
    private let fileURL: URL?

    /// fileURL nil keeps the log in memory only (tests).
    init(fileURL: URL?, now: Date = Date()) {
        self.fileURL = fileURL
        var hadCoordinates = false
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([WeatherLogEntry].self, from: data) {
            entries = decoded
            hadCoordinates = data.range(of: Data("\"latitude\"".utf8)) != nil
        }
        prune(now: now)
        if hadCoordinates { save() }   // once: takes the old lines' coordinates out of the file
    }

    /// Writes the weather line for a listening line. `reading` nil means it couldn't be had.
    mutating func add(playID: UUID, at: Date, reading: WeatherReading?, note: String? = nil, now: Date = Date()) {
        guard !entries.contains(where: { $0.playID == playID }) else { return }
        var entry = WeatherLogEntry(playID: playID, at: at)
        if let reading {
            entry.place = reading.place
            entry.observedAt = reading.observedAt
            entry.temperatureF = reading.temperatureF
            entry.rainInches = reading.rainInches
            entry.snowInches = reading.snowInches
            entry.windMph = reading.windMph
            entry.gustMph = reading.gustMph
            entry.cloudCoverPercent = reading.cloudCoverPercent
            entry.isDaytime = reading.isDaytime
            entry.sunWattsPerSquareMeter = reading.sunWattsPerSquareMeter
            entry.luxEstimate = reading.luxEstimate
        } else {
            entry.note = note ?? "no weather"
        }
        entries.append(entry)
        prune(now: now)
        save()
    }

    /// Nothing is kept past a year, the same as the listening log.
    mutating func prune(now: Date = Date()) {
        entries.removeAll { now.timeIntervalSince($0.at) > PlayLog.keepFor }
    }

    /// Adds a backup's lines that aren't here already. Returns how many were new.
    @discardableResult
    mutating func merge(_ others: [WeatherLogEntry], now: Date = Date()) -> Int {
        let have = Set(entries.map(\.playID))
        let new = others.filter { !have.contains($0.playID) }
        entries = (entries + new).sorted { $0.at < $1.at }
        let before = entries.count
        prune(now: now)
        save()
        return new.count - (before - entries.count)
    }

    mutating func clear() {
        entries = []
        save()
    }

    /// iCloud sync: another device used "Clear All History and Logs" at `date`.
    mutating func remove(through date: Date) {
        let before = entries.count
        entries.removeAll { $0.at <= date }
        if entries.count != before { save() }
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// The whole log as a spreadsheet (CSV), newest first. "Started" and "Play ID" match the listening log's lines.
    var csv: String {
        let stamp = ISO8601DateFormatter()
        stamp.timeZone = .current
        func cell(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        func number(_ value: Double?) -> String { value.map { String(format: "%g", $0) } ?? "" }
        var lines = ["Started,Play ID,Place,Temperature F,Rain Inches (15 min),Snow Inches (15 min),Wind MPH,Gust MPH,Cloud Cover %,Daytime,Sun W/m2,Lux (estimate),Reading Time,Note"]
        for e in entries.reversed() {
            lines.append([
                cell(stamp.string(from: e.at)), cell(e.playID.uuidString), cell(e.place ?? ""),
                number(e.temperatureF), number(e.rainInches), number(e.snowInches),
                number(e.windMph), number(e.gustMph), e.cloudCoverPercent.map(String.init) ?? "",
                e.isDaytime.map { $0 ? "yes" : "no" } ?? "", number(e.sunWattsPerSquareMeter),
                e.luxEstimate.map(String.init) ?? "", cell(e.observedAt.map(stamp.string(from:)) ?? ""), cell(e.note ?? ""),
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}

/// The weather log as a .csv file for the share sheet.
struct WeatherLogFile: Transferable {
    let log: WeatherLog
    var system = Household.current

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.log.csv.utf8) }
            .suggestedFileName { "Sonos Driver Weather Log\($0.system.isEmpty ? "" : " " + Household.safe($0.system)).csv" }
    }
}

/// Where the weather comes from. Two free services, no account or key:
/// - ipwho.is says roughly where the internet connection is (city level, from its public IP).
/// - Open-Meteo gives the current weather for coordinates. Free for non-commercial use.
/// Nothing about Dean or his library is sent: ipwho.is sees the connection's IP (as any website
/// does), and Open-Meteo gets coordinates rounded to a tenth of a degree. The coordinates stay
/// in memory only; the log keeps just the city (Dean, 2.96).
enum WeatherService {
    static let userAgent = "SonosDriver/1.0 (iOS app)"
    /// Rapid plays share one reading; the weather service only updates every 15 minutes anyway.
    static let readingLife: TimeInterval = 15 * 60
    /// The rough location is asked for again after this long, in case the phone has travelled.
    static let locationLife: TimeInterval = 6 * 3600

    struct Location: Equatable {
        var place: String
        var latitude: Double
        var longitude: Double
    }

    private static var cachedReading: (reading: WeatherReading, at: Date)?
    private static var cachedLocation: (location: Location, at: Date)?

    /// The weather now, or why not. Never throws; playback never waits on this.
    @MainActor
    static func current(now: Date = Date()) async -> (reading: WeatherReading?, note: String?) {
        if let cached = cachedReading, now.timeIntervalSince(cached.at) < readingLife { return (cached.reading, nil) }
        var location = cachedLocation.flatMap { now.timeIntervalSince($0.at) < locationLife ? $0.location : nil }
        if location == nil {
            guard let data = await fetch("https://ipwho.is/"), let found = parseLocation(data) else {
                return (nil, "no weather: couldn't find the rough location")
            }
            cachedLocation = (found, now)
            location = found
        }
        guard let location, let data = await fetch(weatherURL(for: location)), var reading = parseWeather(data) else {
            return (nil, "no weather: the weather service didn't answer")
        }
        reading.place = location.place
        reading.latitude = location.latitude
        reading.longitude = location.longitude
        cachedReading = (reading, now)
        return (reading, nil)
    }

    static func weatherURL(for location: Location) -> String {
        "https://api.open-meteo.com/v1/forecast?latitude=\(location.latitude)&longitude=\(location.longitude)"
            + "&current=temperature_2m,rain,showers,snowfall,wind_speed_10m,wind_gusts_10m,cloud_cover,is_day,shortwave_radiation"
            + "&temperature_unit=fahrenheit&wind_speed_unit=mph&precipitation_unit=inch&timeformat=unixtime"
    }

    private static func fetch(_ address: String) async -> Data? {
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// ipwho.is's reply → a city and coordinates rounded to a tenth of a degree.
    static func parseLocation(_ data: Data) -> Location? {
        struct Reply: Decodable {
            var success: Bool?
            var city: String?
            var region: String?
            var latitude: Double?
            var longitude: Double?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.success != false,
              let latitude = reply.latitude, let longitude = reply.longitude else { return nil }
        let place = [reply.city, reply.region].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return Location(place: place, latitude: (latitude * 10).rounded() / 10, longitude: (longitude * 10).rounded() / 10)
    }

    /// Open-Meteo's reply → a reading. Rain is steady rain plus showers.
    static func parseWeather(_ data: Data) -> WeatherReading? {
        struct Reply: Decodable {
            struct Current: Decodable {
                var time: Double?
                var temperature_2m: Double?
                var rain: Double?
                var showers: Double?
                var snowfall: Double?
                var wind_speed_10m: Double?
                var wind_gusts_10m: Double?
                var cloud_cover: Double?
                var is_day: Double?
                var shortwave_radiation: Double?
            }
            var current: Current
        }
        guard let current = (try? JSONDecoder().decode(Reply.self, from: data))?.current else { return nil }
        var reading = WeatherReading()
        reading.observedAt = current.time.map(Date.init(timeIntervalSince1970:))
        reading.temperatureF = current.temperature_2m
        if current.rain != nil || current.showers != nil { reading.rainInches = (current.rain ?? 0) + (current.showers ?? 0) }
        reading.snowInches = current.snowfall
        reading.windMph = current.wind_speed_10m
        reading.gustMph = current.wind_gusts_10m
        reading.cloudCoverPercent = current.cloud_cover.map { Int($0.rounded()) }
        reading.isDaytime = current.is_day.map { $0 > 0 }
        reading.sunWattsPerSquareMeter = current.shortwave_radiation
        return reading
    }

    /// Outdoor light from sunlight's power. Daylight is roughly 120 lux per watt per square meter
    /// (full sun ≈ 1000 W/m² ≈ 120,000 lux). Night comes out as 0; real moonlight is under 1 lux.
    static func lux(fromSun wattsPerSquareMeter: Double) -> Int {
        max(0, Int((wattsPerSquareMeter * 120).rounded()))
    }
}
