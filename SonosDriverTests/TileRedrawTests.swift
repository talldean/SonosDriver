#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import SonosDriver

/// Channel tiles redraw only when their own Channel changes, not every time the app does (2.83).
final class TileRedrawTests: SandboxedTestCase {
    @MainActor
    func testTilesStayPutWhileWhatIsPlayingChangesAndOnlyTheChangedOneRedraws() throws {
        let model = AppModel()
        let room = SonosPlayer(id: "RINCON_TILES", name: "Kitchen", host: "127.0.0.1")
        model.groups = [SonosGroup(id: "tiles", coordinator: room, members: [room])]
        model.connection = .connected
        let channels = (0..<20).map { Fixture.playlist("tile\($0)", "Tile \($0)", genre: .jazz, favorite: true) }
        for channel in channels { model.library.upsert(channel) }

        let atStart = ListenTile.drawCount
        let host = UIHostingController(rootView: ContentView().environmentObject(model))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
            model.nowPlaying = NowPlaying()
        }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
        func probe(_ phase: String) {
            print("TILE PROBE \(phase): draws \(ListenTile.drawCount), eqCalls \(ListenTile.eqCalls), eqFalse \(ListenTile.eqFalse), "
                  + "appears \(ListenTile.appearCount), first difference: \(ListenTile.firstDifference.isEmpty ? "none" : ListenTile.firstDifference)")
        }
        probe("before the screen")
        host.view.layoutIfNeeded()
        settle()
        let firstShow = ListenTile.drawCount - atStart
        probe("after first show")
        XCTAssertGreaterThan(firstShow, 0, "the home screen shows tiles")

        let before = ListenTile.drawCount
        model.nowPlaying.title = "A Song"
        settle()
        probe("after playing changed")
        let other = SonosPlayer(id: "RINCON_TILES2", name: "Den", host: "127.0.0.1")
        model.groups = [SonosGroup(id: "tiles", coordinator: room, members: [room]),
                        SonosGroup(id: "den", coordinator: other, members: [other])]
        settle()
        probe("after rooms changed")
        XCTAssertEqual(ListenTile.drawCount, before, "no tile redraws when what's playing or the rooms change")

        let afterRooms = ListenTile.drawCount
        model.library.toggleFavorite(channels[3])
        settle()
        let redrawn = ListenTile.drawCount - afterRooms
        probe("after one unfavorite")
        // The three numbers, for Principal (2.83): find "TILE COUNTS" in the test log.
        print("TILE COUNTS first show: \(firstShow), after playing and rooms changed: \(afterRooms - before), after one unfavorite: \(redrawn)")
        XCTAssertLessThanOrEqual(redrawn, 2, "unfavoriting one Channel redrew \(redrawn) tiles")
    }
}
#endif
