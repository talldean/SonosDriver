import XCTest
@testable import SonosDriver

/// The tests run inside the app, so they share its real library.json and UserDefaults.
/// Each test saves those first and puts them back afterwards, so your own library is never touched.
final class SandboxedState {
    static let libraryURL = URL.documentsDirectory.appendingPathComponent("library.json")
    static let defaultsKeys = ["sourceFilter", "sourceAliases", "tuneInProSN", "selectedRoomName", "lastKnownHost", "relookedTalkGenres", "disabledSources", "disabledGenres", "relookedTuneInNames", "removedAudibleBooks", "groupPresets", "maxJoinVolume", "maxVolume", "iCloudSyncLastSettings", "serviceTypeList", "serviceDescriptorCount"]

    private var savedLibrary: Data?
    private var savedLedger: Data?
    private var savedDefaults: [String: Any] = [:]
    private var savedGroupDefaults: [String: Any] = [:]

    init() {
        savedLibrary = try? Data(contentsOf: Self.libraryURL)
        try? FileManager.default.removeItem(at: Self.libraryURL)
        savedLedger = try? Data(contentsOf: SyncLedger.fileURL)
        try? FileManager.default.removeItem(at: SyncLedger.fileURL)
        for key in Self.defaultsKeys {
            if let value = UserDefaults.standard.object(forKey: key) { savedDefaults[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Presets and volume caps live in the App Group store, shared with the widget.
        for key in AppGroup.sharedKeys {
            if let value = AppGroup.defaults.object(forKey: key) { savedGroupDefaults[key] = value }
            AppGroup.defaults.removeObject(forKey: key)
        }
    }

    func restore() {
        if let savedLedger {
            try? savedLedger.write(to: SyncLedger.fileURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: SyncLedger.fileURL)
        }
        if let savedLibrary {
            try? savedLibrary.write(to: Self.libraryURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: Self.libraryURL)
        }
        for key in Self.defaultsKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        for key in AppGroup.sharedKeys {
            if let value = savedGroupDefaults[key] {
                AppGroup.defaults.set(value, forKey: key)
            } else {
                AppGroup.defaults.removeObject(forKey: key)
            }
        }
    }
}

/// Base class for tests that create a LibraryStore or AppModel.
class SandboxedTestCase: XCTestCase {
    private var sandbox: SandboxedState?

    override func setUp() {
        super.setUp()
        sandbox = SandboxedState()
    }

    override func tearDown() {
        sandbox?.restore()
        sandbox = nil
        super.tearDown()
    }
}

enum Fixture {
    /// A classic TuneIn station, the form the library stores.
    static func station(_ guideID: String, _ title: String, genre: Genre? = nil, favorite: Bool = false) -> Listen {
        var listen = TuneIn.station(guideID: guideID, title: title, subtitle: "", artURL: nil)
        listen.genre = genre
        listen.isFavorite = favorite
        return listen
    }

    /// A YouTube Music playlist (service 284), in the form Sonos Favorites gives us.
    static func playlist(_ id: String, _ title: String, genre: Genre? = nil, favorite: Bool = false,
                         plays: [Date] = [], lastStarted: Date? = nil) -> Listen {
        var listen = Listen(title: title, uri: "x-rincon-cpcontainer:1006004c\(id)?sid=284&flags=76&sn=32",
                            metadata: "", artURL: nil)
        listen.genre = genre
        listen.isFavorite = favorite
        listen.plays = plays
        listen.lastStarted = lastStarted
        return listen
    }

    /// A fixed local time, so time-of-day tests don't depend on when they run.
    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
}
