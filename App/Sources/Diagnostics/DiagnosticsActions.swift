import AppKit
import AppCore

/// "Report a bug" and "save diagnostics". Everything stays on this Mac until the user sends it themselves:
/// no network calls, no analytics.
@MainActor
struct DiagnosticsActions {
    let model: CleaningViewModel
    let settings: AppSettings

    /// Copies the redacted diagnostics to the clipboard and opens the mail composer. Returns a message for the UI.
    func reportBug() -> String {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(renderedReport(), forType: .string)

        let name = AppEnvironment.displayName
        let body = String(localized: "feedback.mail.body")
        let subject = String(localized: "feedback.mail.subject \(name)")
        guard let url = FeedbackLink.url(base: AppEnvironment.feedbackURL, subject: subject, body: body)
        else {
            return String(localized: "feedback.copied.noAddress")
        }
        NSWorkspace.shared.open(url)
        return String(localized: "feedback.copied")
    }

    /// Writes the redacted diagnostics to a .txt on the Desktop and reveals it in Finder.
    func saveToDesktop() -> String {
        guard let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else {
            return String(localized: "diagnostics.save.noDesktop")
        }
        let stamp = Self.fileStamp.string(from: Date())
        let file = desktop.appendingPathComponent("\(AppEnvironment.displayName) diagnostics \(stamp).txt", isDirectory: false)
        do {
            try renderedReport().write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return String(localized: "diagnostics.save.failed \(error.localizedDescription)")
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
        return String(localized: "diagnostics.save.done \(file.lastPathComponent)")
    }

    private func renderedReport() -> String {
        DiagnosticsReport.render(snapshot(), redactor: .forCurrentUser())
    }

    private func snapshot() -> DiagnosticsSnapshot {
        let info = Bundle.main.infoDictionary
        return DiagnosticsSnapshot(
            appName: AppEnvironment.displayName,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "?",
            appBuild: info?["CFBundleVersion"] as? String ?? "?",
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            macModel: Self.macModel(),
            language: Locale.preferredLanguages.first ?? "?",
            settings: settings.diagnosticEntries,
            scanSummary: model.diagnosticsScanSummary,
            journalLines: DeletionJournal().recentLines(),
            generatedAt: Date()
        )
    }

    private static func macModel() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return "?" }
        return String(cString: buffer)
    }

    private static let fileStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter
    }()
}
