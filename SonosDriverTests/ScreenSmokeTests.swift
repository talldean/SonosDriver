#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import SonosDriver

/// Smoke tests (Dean, 2.68): each main screen is put on screen with a small made-up library and
/// must draw something without crashing. Lightweight on purpose: no taps, no layout checks, no
/// real speakers and no network (the pretend speaker is at 127.0.0.1, and Channels have no cover
/// art to download). Each test keeps a picture of what it drew, attached to the test result.
///
/// Not covered here: the widgets and the Lock Screen controller. Their views live in the widget
/// extension, which the tests can't load.
final class ScreenSmokeTests: SandboxedTestCase {

    // MARK: The screens

    @MainActor
    func testHomeScreenDrawsWithChannelsAndSomethingPlaying() throws {
        let model = playingModel()
        try draw(ContentView(), model, named: "Home")
        quiet(model)
    }

    @MainActor
    func testHomeScreenDrawsWithNoChannelsAndNothingPlaying() throws {
        let model = AppModel()
        model.groups = [Self.room]
        model.connection = .connected
        try draw(ContentView(), model, named: "Home, empty")
        quiet(model)
    }

    @MainActor
    func testLookingForSonosScreenDraws() throws {
        let model = AppModel()
        model.connection = .searching
        try draw(ContentView(), model, named: "Looking for Sonos")
    }

    @MainActor
    func testNotOnWiFiScreenDraws() throws {
        let model = AppModel()
        model.connection = .notOnWiFi
        try draw(ContentView(), model, named: "Not on Wi-Fi")
    }

    @MainActor
    func testLocalNetworkOffScreenDraws() throws {
        let model = AppModel()
        model.connection = .localNetworkDenied
        try draw(ContentView(), model, named: "Local Network off")
    }

    @MainActor
    func testNoSonosFoundScreenDraws() throws {
        let model = AppModel()
        model.connection = .failed("No speakers answered.")
        try draw(ContentView(), model, named: "No Sonos found")
    }

    @MainActor
    func testPlayerDrawsForAStationAndForAPlaylist() throws {
        let model = playingModel()
        try draw(NowPlayingBar(), model, named: "Player, station")
        model.nowPlaying.sourceURI = Self.jazzMix.uri
        model.nowPlaying.title = "So What"
        model.nowPlaying.artist = "Miles Davis"
        model.nowPlaying.trackCount = 12
        try draw(NowPlayingBar(), model, named: "Player, playlist")
        quiet(model)
    }

    @MainActor
    func testSettingsDrawsFoldedAndWithEverySectionOpen() throws {
        let model = playingModel()
        let sections = ["speakers", "sources", "genres", "volume", "notifications", "privacy", "diagnostics", "developer"]
            .map { "settingsOpen.\($0)" }
        let before = sections.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(sections, before) {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        for key in sections { UserDefaults.standard.set(false, forKey: key) }
        try draw(SettingsView(), model, named: "Settings, folded")
        for key in sections { UserDefaults.standard.set(true, forKey: key) }
        try draw(SettingsView(), model, named: "Settings, open")
        quiet(model)
    }

    @MainActor
    func testRoomsScreenDraws() throws {
        let model = playingModel()
        try draw(RoomsView(), model, named: "Rooms")
        quiet(model)
    }

    @MainActor
    func testChannelSearchScreenDraws() throws {
        let model = playingModel()
        try draw(ChannelSearchView(), model, named: "Search")
        quiet(model)
    }

    @MainActor
    func testFindATuneInChannelScreenDraws() throws {
        let model = playingModel()
        // No words to search for, so it never asks TuneIn anything.
        try draw(TuneInSearchView(), model, named: "Find a TuneIn Channel")
        quiet(model)
    }

    // MARK: Made-up data

    private static let kitchen = SonosPlayer(id: "RINCON_TEST1", name: "Kitchen", host: "127.0.0.1")
    private static let office = SonosPlayer(id: "RINCON_TEST2", name: "Office", host: "127.0.0.1")
    private static let room = SonosGroup(id: "test", coordinator: kitchen, members: [kitchen, office])
    private static let jazzMix = Fixture.playlist("jm", "Jazz Mix", genre: .jazz, favorite: true)

    /// Connected, a few Channels, and a station playing in Kitchen + 1.
    @MainActor
    private func playingModel() -> AppModel {
        let model = AppModel()
        let kexp = Fixture.station("s24861", "KEXP", genre: .rock, favorite: true)
        for listen in [kexp, Self.jazzMix,
                       Fixture.station("s1111", "Jazz A", genre: .jazz, favorite: true),
                       Fixture.station("s2222", "Morning News", genre: nil, favorite: false)] {
            model.library.upsert(listen)
        }
        model.groups = [Self.room]
        model.connection = .connected
        var playing = NowPlaying()
        playing.state = .playing
        playing.title = "KEXP"
        playing.volume = 25
        playing.sourceURI = kexp.uri
        model.nowPlaying = playing
        return model
    }

    /// Stops the play-history timer from saving anything after the test (as in AppModelTests).
    @MainActor
    private func quiet(_ model: AppModel) {
        model.nowPlaying = NowPlaying()
    }

    // MARK: Drawing

    /// Puts the screen in a window, lets it settle, and checks that something was drawn.
    @MainActor
    private func draw<Screen: View>(_ screen: Screen, _ model: AppModel, named name: String,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        let host = UIHostingController(rootView: screen.environmentObject(model))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        // A moment for SwiftUI to build the screen and run its first tasks.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        let size = host.view.bounds.size
        XCTAssertGreaterThan(size.width, 100, "\(name): the screen has no width", file: file, line: line)
        XCTAssertGreaterThan(size.height, 100, "\(name): the screen has no height", file: file, line: line)
        guard size.width > 0, size.height > 0 else { return }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: picture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        // Only a window that's really on screen is sure to give a true picture.
        guard scene != nil else { return }
        XCTAssertGreaterThan(Self.shades(in: picture), 1, "\(name): the screen drew as one flat color", file: file, line: line)
    }

    /// How many different shades a picture has, sampled on a coarse grid. A blank screen has one.
    private static func shades(in picture: UIImage) -> Int {
        guard let image = picture.cgImage else { return 0 }
        let width = 48, height = 96
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return 0 }
        var seen = Set<UInt32>()
        for i in stride(from: 0, to: pixels.count, by: 4) {
            // Rounded a little, so tiny differences in a gradient don't count as a drawing.
            let r = UInt32(pixels[i] >> 3), g = UInt32(pixels[i + 1] >> 3), b = UInt32(pixels[i + 2] >> 3)
            seen.insert(r << 16 | g << 8 | b)
        }
        return seen.count
    }
}
#endif
