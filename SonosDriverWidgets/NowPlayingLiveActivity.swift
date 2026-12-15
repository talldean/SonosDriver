import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// Lock Screen and Dynamic Island version of the Now Playing bar.
struct NowPlayingLiveActivity: Widget {
    static let openAppURL = WidgetLinks.openApp

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingAttributes.self) { context in
            LockScreenNowPlaying(state: context.state)
                .padding(14)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(Self.openAppURL)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LockScreenArtwork(data: state.artwork).frame(width: 44, height: 44)
                }
                DynamicIslandExpandedRegion(.center) {
                    LockScreenTitleBlock(state: state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LockScreenTopButtons(state: state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        LockScreenVolumeRow(state: state)
                        LockScreenTransportRow(state: state)
                    }
                }
            } compactLeading: {
                Image(systemName: "hifispeaker.fill")
            } compactTrailing: {
                Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
            } minimal: {
                Image(systemName: "hifispeaker.fill")
            }
            .widgetURL(Self.openAppURL)
        }
    }
}
