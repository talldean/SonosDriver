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
