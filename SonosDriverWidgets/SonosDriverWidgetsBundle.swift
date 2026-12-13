import SwiftUI
import WidgetKit

@main
struct SonosDriverWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingLiveActivity()
        NowPlayingWidget()
        NowPlayingWideWidget()
    }
}
