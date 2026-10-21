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
        let body = "Опишите, что произошло и что вы ожидали:\n\n\n"
            + "Диагностика уже в буфере обмена — вставьте её сюда (⌘V). Личные пути и имена в ней удалены."
        guard let url = FeedbackLink.url(base: AppEnvironment.feedbackURL, subject: "\(name): сообщение об ошибке", body: body)
        else {
            return "Диагностика скопирована. Адрес для отчётов не настроен — вставьте её в сообщение вручную."
        }
        NSWorkspace.shared.open(url)
        return "Диагностика скопирована в буфер — вставьте её в письмо (⌘V)."
    }

    /// Writes the redacted diagnostics to a .txt on the Desktop and reveals it in Finder.
    func saveToDesktop() -> String {
        guard let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else {
            return "Не удалось найти рабочий стол."
        }
        let stamp = Self.fileStamp.string(from: Date())
        let file = desktop.appendingPathComponent("\(AppEnvironment.displayName) diagnostics \(stamp).txt", isDirectory: false)
        do {
            try renderedReport().write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return "Не удалось сохранить файл: \(error.localizedDescription)"
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
        return "Диагностика сохранена на рабочем столе: \(file.lastPathComponent)"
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
