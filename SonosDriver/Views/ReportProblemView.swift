import MessageUI
import SwiftUI

/// "Report a Problem": an email with the diagnostics attached. The person only types what went wrong.
enum ProblemReport {
    /// Where reports go. Kept here only, never in visible text. (Apple's own email screen
    /// does show it in the To line; hiding it there would need a relay service.)
    static let destination = "REMOVED"

    /// The technical details sent along: build, device, speakers and rooms, plus the Diagnostics text.
    @MainActor
    static func details(model: AppModel, diagnostics: String) -> String {
        let device = UIDevice.current
        var parts = [
            "Device: \(device.model), \(device.systemName) \(device.systemVersion)",
            "Connection: \(String(describing: model.connection))",
        ]
        let groups = model.groups.map { group in
            "  " + group.members.map(\.name).joined(separator: " + ") + (group.id == model.selectedGroup?.id ? "  (selected)" : "")
        }
        if !groups.isEmpty { parts.append("Rooms:\n" + groups.joined(separator: "\n")) }
        let channels = model.library.listens
        parts.append("Channels: \(channels.count) (\(channels.filter(\.isFavorite).count) favorites)")
        return diagnostics + "\n\n" + parts.joined(separator: "\n\n")
    }
}

extension ProblemReport {
    /// For phones where Apple Mail isn't set up: a mailto link, which iOS hands to the default
    /// mail app (Gmail, Outlook, ...). Links can't carry attachments, so the details go in the
    /// body, cut short to keep the link a safe length.
    static func mailtoURL(details: String, limit: Int = 1500) -> URL? {
        link(scheme: "mailto", host: nil, path: destination, to: nil, details: details, limit: limit)
    }

    /// Links to try, in order, when Apple Mail isn't set up. Gmail and Outlook are asked
    /// directly first: a plain mailto link goes to whichever app iOS has down as the mail
    /// handler, and on Dean's phone that was a transit app that claims mailto (1.54).
    /// A link for an app that isn't installed simply doesn't open, and the next is tried.
    static func mailLinks(details: String) -> [URL] {
        [link(scheme: "googlegmail", host: "co", path: "", to: destination, details: details),
         link(scheme: "ms-outlook", host: "compose", path: "", to: destination, details: details),
         mailtoURL(details: details)].compactMap { $0 }
    }

    private static func link(scheme: String, host: String?, path: String, to: String?, details: String, limit: Int = 1500) -> URL? {
        var short = details
        if short.count > limit { short = String(short.prefix(limit)) + "\n…" }
        let body = Messages.text(.reportBody) + "\n\n\n\n----\n" + short
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.path = path
        parts.queryItems = (to.map { [URLQueryItem(name: "to", value: $0)] } ?? [])
            + [URLQueryItem(name: "subject", value: Messages.text(.reportSubject)),
               URLQueryItem(name: "body", value: body)]
        // Mail apps read "+" as a space unless it's escaped.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// The diagnostics as a file, for the Share sheet (the last resort: no mail app at all).
    static func file(details: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SonosDriver diagnostics.txt")
        do { try details.write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }
}

/// The Share sheet, for the diagnostics file.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Apple's email screen, filled in and ready to send.
struct ReportProblemMail: UIViewControllerRepresentable {
    let details: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([ProblemReport.destination])
        mail.setSubject(Messages.text(.reportSubject))
        mail.setMessageBody(Messages.text(.reportBody), isHTML: false)
        if let data = details.data(using: .utf8) {
            mail.addAttachmentData(data, mimeType: "text/plain", fileName: "SonosDriver diagnostics.txt")
        }
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: { dismiss() }) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: () -> Void
        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            dismiss()
        }
    }
}
