import ActivityKit
import UIKit

/// Keeps the Lock Screen / Dynamic Island Live Activity in step with what's playing.
///
/// Updates only happen while the app is running: in the foreground (every poll), or briefly
/// in the background after a Live Activity button is pressed. Without a push server, changes
/// made elsewhere (a new track, the Sonos app) show up the next time either of those happens.
@MainActor
final class LiveActivityController {
    private var activity: Activity<NowPlayingAttributes>?
    private var lastState: NowPlayingAttributes.ContentState?
    private var artwork: (url: URL, data: Data?)?
    /// The one iOS will start by itself at the Lock Screen Turn-On Time (2.36). Not showing yet.
    private var scheduled: Activity<NowPlayingAttributes>?

    /// Whether a Live Activity is showing, so background refreshes can skip work when it isn't.
    var isActive: Bool {
        guard let activity else { return false }
        return activity.activityState == .active || activity.activityState == .stale
    }

    init() {
        // Pick up the activity from a previous launch, and close any extras.
        var existing = Activity<NowPlayingAttributes>.activities
        // The one waiting for the turn-on time isn't an extra; keep it apart.
        if let waiting = LockScreenWake.scheduled(), let index = existing.firstIndex(where: { $0.id == waiting.id }) {
            scheduled = existing.remove(at: index)
        } else {
            LockScreenWake.clearScheduled()
        }
        activity = existing.first
        for extra in existing.dropFirst() {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: Lock Screen Turn-On Time (2.36)

    /// Once the scheduled one's time has come, it is the Lock Screen controller: take it over,
    /// or close it if a controller was already showing.
    private func adoptFired(now: Date) async {
        guard let waiting = scheduled, let stored = LockScreenWake.scheduled(), stored.fire <= now else { return }
        scheduled = nil
        LockScreenWake.clearScheduled()
        guard waiting.activityState == .active || waiting.activityState == .stale else { return }
        if isActive {
            await waiting.end(nil, dismissalPolicy: .immediate)
        } else {
            activity = waiting
            lastState = nil
        }
    }

    /// Keeps tomorrow's turn-on scheduled (or cancels it when the setting is off or the time moved).
    /// iOS only accepts the request in the foreground or from a Lock Screen button; anywhere
    /// else it fails quietly and the next call tries again.
    /// - Parameter state: what the controller shows when it turns on, before the app has run.
    func syncWake(_ state: NowPlayingAttributes.ContentState, now: Date = Date()) async {
        await adoptFired(now: now)
        let wanted = LockScreenWake.wanted(after: now)
        if let waiting = scheduled {
            if let wanted, let stored = LockScreenWake.scheduled(), abs(stored.fire.timeIntervalSince(wanted)) < 1 { return }
            scheduled = nil
            LockScreenWake.clearScheduled()
            await waiting.end(nil, dismissalPolicy: .immediate)
        }
        guard let wanted, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if #available(iOS 26.0, *) {
            scheduled = try? Activity.request(
                attributes: NowPlayingAttributes(),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil,
                style: .standard,
                alertConfiguration: AlertConfiguration(title: "Sonos Driver", body: "Start the music from here.", sound: .default),
                start: wanted
            )
            if let scheduled { LockScreenWake.setScheduled(id: scheduled.id, fire: wanted) }
        }
    }

    /// - Parameter canStart: whether a new activity may be started (only allowed in the foreground).
    func update(_ state: NowPlayingAttributes.ContentState, artURL: URL?, canStart: Bool) async {
        var state = state
        state.artwork = await thumbnail(for: artURL)
        await adoptFired(now: Date())

        if let current = activity, current.activityState == .active || current.activityState == .stale {
            guard state != lastState else { return }
            lastState = state
            await current.update(ActivityContent(state: state, staleDate: nil))
        } else if canStart, ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(
                attributes: NowPlayingAttributes(),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            lastState = activity == nil ? nil : state
        }
    }

    /// A small JPEG for the Live Activity, which can't load images from URLs itself.
    /// ActivityKit caps the whole state at 4 KB, so the thumbnail is dropped if it's too big.
    private func thumbnail(for url: URL?) async -> Data? {
        guard let url else { return nil }
        if let artwork, artwork.url == url { return artwork.data }
        var result: Data?
        if let data = try? await URLSession.shared.data(from: url).0, let image = UIImage(data: data) {
            let size = CGSize(width: 48, height: 48)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let jpeg = small.jpegData(compressionQuality: 0.5), jpeg.count < 2000 { result = jpeg }
        }
        artwork = (url, result)
        return result
    }
}
