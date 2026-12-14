import MessageUI
import SwiftUI

/// "Report a Problem": an email with the diagnostics attached. The person only types what went wrong.
enum ProblemReport {
    /// Where reports go. Never in visible text. (Apple's own email screen does show it in the To
    /// line; hiding it there would need a relay service.) Not in the repo either (Dec 14): the Mac
    /// build fills it in from ~/.sonosdriver/private.env through Info.plist (Config/private-settings.sh).
    /// Empty when built without that file: the email then opens with no To address.
    static let destination: String = {
        let value = (Bundle.main.object(forInfoDictionaryKey: "ReportProblemAddress") as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
        return value.contains("@") ? value : ""
    }()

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
    /// mail app chosen in Settings (Dean, 1.56: use that default, never a particular app). Links can't carry attachments, so the details go in the
    /// body, cut short to keep the link a safe length.
    static func mailtoURL(details: String, limit: Int = 1500) -> URL? {
        var short = details
        if short.count > limit { short = String(short.prefix(limit)) + "\n…" }
        let body = Messages.text(.reportBody) + "\n\n\n\n----\n" + short
        // Built by hand in the plainest form mail apps accept (RFC 6068): everything but
        // letters, digits and -._~ is percent-escaped, so nothing in the diagnostics can be
        // read as part of the link.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escaped(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
        return URL(string: "mailto:\(destination)?subject=\(escaped(Messages.text(.reportSubject)))&body=\(escaped(body))")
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
        mail.setToRecipients(ProblemReport.destination.isEmpty ? [] : [ProblemReport.destination])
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
