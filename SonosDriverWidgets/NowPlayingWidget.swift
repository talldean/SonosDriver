import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// Home Screen widget. There's no App Group (a free Personal Team can't use one), so the widget
// can't read the app's data. Instead it finds the speakers itself and asks them what's playing,
// and its buttons talk to the speaker directly. Next/previous Channel need the app's library,
// so those two buttons hand off to the app like the Lock Screen ones do.

// Which room: the one pinned with Edit Widget; otherwise the one it showed last time (it stays
// there when paused), switching only when another group starts playing. See WidgetRoomChoice.

// MARK: Configuration

struct NowPlayingWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Now Playing"
    static var description = IntentDescription("Shows what's playing on a Sonos room, with controls.")

    @Parameter(title: "Room", description: "Leave empty to show whichever room is playing.")
    var room: String?
}

// MARK: Timeline

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let state: WidgetNowPlaying
}

struct NowPlayingProvider: AppIntentTimelineProvider {
    static func isBig(_ family: WidgetFamily) -> Bool { family == .systemLarge || family == .systemExtraLarge }

    /// The second Extra Large widget, which shows sixteen suggestions.
    var wide = false

    /// How many suggestions this widget has room for, so a preview knows what "full" means.
    private func room(in family: WidgetFamily) -> Int {
        wide ? WidgetSuggestions.wideCount : (Self.isBig(family) ? WidgetSuggestions.count : 0)
    }

    /// Also the widget gallery's preview: real data when it fills the widget, else a full sample (2.48).
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: .now, state: WidgetSample.state(needs: room(in: context.family)))
    }

    func snapshot(for configuration: NowPlayingWidgetConfiguration, in context: Context) async -> NowPlayingEntry {
        context.isPreview ? NowPlayingEntry(date: .now, state: WidgetSample.state(room: configuration.room, needs: room(in: context.family)))
                          : NowPlayingEntry(date: .now, state: await WidgetSonos.snapshot(room: configuration.room, big: Self.isBig(context.family)))
    }

    func timeline(for configuration: NowPlayingWidgetConfiguration, in context: Context) async -> Timeline<NowPlayingEntry> {
        // Right after a button press: show its predicted look, and check the speakers when the hold ends.
        if let held = WidgetCache.held(forRoom: configuration.room) {
            return Timeline(entries: [NowPlayingEntry(date: .now, state: held.state)], policy: .after(held.until))
        }
        var state = await WidgetSonos.snapshot(room: configuration.room, big: Self.isBig(context.family))
        if state.problem == nil, !state.host.isEmpty {
            WidgetCache.setHost(state.host, forRoom: configuration.room)
            WidgetCache.save(state)
        } else if let problem = state.problem, var last = WidgetCache.lastSeen(forRoom: configuration.room) {
            // Away from the speakers (another Wi-Fi, or none): keep the last full look, dimmed,
            // rather than a big empty widget (Dean, Dec 19).
            last.offline = problem
            state = last
        }
        // Look again in 15 minutes, or just after a sleep timer runs out, whichever comes first.
        var next = Date.now.addingTimeInterval(15 * 60)
        if let ends = state.sleepEndsAt, ends > .now { next = min(next, ends.addingTimeInterval(5)) }
        return Timeline(entries: [NowPlayingEntry(date: .now, state: state)], policy: .after(next))
    }
}

// MARK: Views

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKinds.nowPlaying, intent: NowPlayingWidgetConfiguration.self,
                               provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetEntryView(state: entry.state)
                .containerBackground(for: .widget) { Color.black.opacity(0.85) }
                .widgetURL(NowPlayingLiveActivity.openAppURL)
        }
        .configurationDisplayName("Now Playing")
        .description("What's playing on Sonos, with play/pause, skip, shuffle, repeat, and volume. The larger sizes add Suggested Listens.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

/// A second Extra Large widget (Dean, 2.44): the Large widget's layout on the left half, and
/// more suggestions on the right.
struct NowPlayingWideWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKinds.nowPlayingWide, intent: NowPlayingWidgetConfiguration.self,
                               provider: NowPlayingProvider(wide: true)) { entry in
            NowPlayingWidgetEntryView(state: entry.state, wide: true)
                .containerBackground(for: .widget) { Color.black.opacity(0.85) }
                .widgetURL(NowPlayingLiveActivity.openAppURL)
        }
        .configurationDisplayName("Now Playing and Suggestions")
        .description("What's playing on Sonos with its controls, beside a larger set of Suggested Listens to start with a tap.")
        .supportedFamilies([.systemExtraLarge])
    }
}

/// Hands the widget's size to the shared view, which takes it as a plain value so tests can
/// draw every size (Dec 15).
private struct NowPlayingWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let state: WidgetNowPlaying
    var wide = false

    var body: some View { NowPlayingWidgetView(family: family, state: state, wide: wide) }
}
