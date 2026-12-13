import SwiftUI

// The sleep timer's mark on the widget and the Lock Screen (2.10): a moon and the time left.
// Tapping it opens the app on its "How long until sleep?" choices. Shared by the app and the
// widget extension.

enum SleepLink {
    /// Opens the app and brings up the sleep timer choices.
    static let url = URL(string: "sonosdriver://sleep")!

    static func opensSleepChoices(_ url: URL) -> Bool { url.scheme == "sonosdriver" && url.host == "sleep" }

    /// When the speaker's timer runs out, from its answer to GetRemainingSleepTimerDuration
    /// ("0:29:58", or empty when no timer is set). nil = no timer.
    static func endsAt(reply: String, now: Date = Date()) -> Date? {
        let parts = reply.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, !parts.contains(nil) else { return nil }
        let seconds = parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        return seconds > 0 ? now.addingTimeInterval(TimeInterval(seconds)) : nil
    }
}

/// A moon and a countdown that ticks by itself (the system draws it, so it keeps going while the
/// app and the widget are asleep). Shows nothing when there's no timer or it has run out.
struct SleepIndicator: View {
    let endsAt: Date?
    var now = Date()
    /// False on the Home Screen widget: just the orange moon (Dean, 2.11).
    var showsTime = true

    static func isOn(_ endsAt: Date?, now: Date = Date()) -> Bool { endsAt.map { $0 > now } ?? false }

    var body: some View {
        if let endsAt, endsAt > now {
            Link(destination: SleepLink.url) {
                HStack(spacing: 3) {
                    Image(systemName: "moon.fill")
                    if showsTime {
                    Text(timerInterval: now...endsAt, countsDown: true)
                        .monospacedDigit()
                        .multilineTextAlignment(.leading)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: endsAt.timeIntervalSince(now) >= 3600 ? 46 : 36, alignment: .leading)
                    }
                }
                .font(showsTime ? .caption.weight(.semibold) : .body.weight(.semibold))
                .frame(minWidth: showsTime ? nil : 30, minHeight: showsTime ? nil : 30)
                .foregroundStyle(Color.orange)
            }
            .accessibilityLabel("Sleep timer is on")
        }
    }
}
