import Foundation

/// Everything that goes into the bug report. Collected by the app, rendered and redacted here.
/// Nothing is sent anywhere: the text only goes to the clipboard or a file the user chooses to share.
public struct DiagnosticsSnapshot: Sendable, Equatable {
    public var appName: String
    public var appVersion: String
    public var appBuild: String
    public var macOSVersion: String
    public var macModel: String
    public var language: String
    /// Preferences as `name: value`; never paths.
    public var settings: [String: String]
    public var scanSummary: String
    /// Last lines of the deletion journal, raw JSON Lines.
    public var journalLines: [String]
    public var generatedAt: Date

    public init(
        appName: String, appVersion: String, appBuild: String, macOSVersion: String, macModel: String,
        language: String, settings: [String: String], scanSummary: String, journalLines: [String], generatedAt: Date
    ) {
        self.appName = appName
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.macOSVersion = macOSVersion
        self.macModel = macModel
        self.language = language
        self.settings = settings
        self.scanSummary = scanSummary
        self.journalLines = journalLines
        self.generatedAt = generatedAt
    }
}

public enum DiagnosticsReport {
    public static let journalLineLimit = 50

    /// Plain text, already redacted.
    public static func render(_ snapshot: DiagnosticsSnapshot, redactor: DiagnosticsRedactor) -> String {
        var lines = [
            "\(snapshot.appName) — диагностика",
            "Сформировано: \(ISO8601DateFormatter().string(from: snapshot.generatedAt))",
            "Личные пути, имена и e-mail удалены. Ничего не отправляется автоматически.",
            "",
            "== Система ==",
            "Версия приложения: \(snapshot.appVersion) (\(snapshot.appBuild))",
            "macOS: \(snapshot.macOSVersion)",
            "Модель Mac: \(snapshot.macModel)",
            "Язык: \(snapshot.language)",
            "",
            "== Настройки ==",
        ]
        lines += snapshot.settings.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        lines += ["", "== Последний скан ==", snapshot.scanSummary, ""]
        let journal = Array(snapshot.journalLines.suffix(journalLineLimit))
        lines.append("== Журнал удалений (последние \(journal.count)) ==")
        lines += journal.isEmpty ? ["(пусто)"] : journal
        return redactor.redact(lines.joined(separator: "\n")) + "\n"
    }

    /// One-screen summary of the last scan: sizes and counts only, no project names.
    public static func scanSummary(state: String, scan: ProviderScan?, isAppRunning: Bool) -> String {
        var lines = ["Состояние: \(state)", "Приложение запущено: \(isAppRunning ? "да" : "нет")"]
        guard let scan else { return (lines + ["Скан: нет данных"]).joined(separator: "\n") }
        lines.append("Можно освободить: \(SizeFormatter.string(fromBytes: scan.safeToClearBytes))")
        lines.append("Проектов найдено: \(scan.projects.count)")
        lines.append("Категорий кеша: \(scan.categories.count)")
        for category in scan.categories {
            lines.append(
                "- \(category.name): \(SizeFormatter.string(fromBytes: category.allocatedBytes)), "
                    + "файлов \(category.fileCount), \(category.safety.rawValue)"
            )
        }
        return lines.joined(separator: "\n")
    }
}

extension DeletionJournal {
    /// The last `count` non-empty lines. Reads at most the final 512 KB, so a long-lived journal stays cheap.
    public func recentLines(_ count: Int = DiagnosticsReport.journalLineLimit) -> [String] {
        guard count > 0, let handle = try? FileHandle(forReadingFrom: fileURL) else { return [] }
        defer { try? handle.close() }
        let window: UInt64 = 512 * 1024
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > window ? size - window : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return [] }
        let text = String(bytes: data, encoding: .utf8) ?? ""
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if start > 0 { lines = Array(lines.dropFirst()) }  // the first line may be cut in the middle
        return Array(lines.suffix(count))
    }
}

extension CleaningViewModel {
    /// Scan summary for the bug report.
    public var diagnosticsScanSummary: String {
        let stateName: String
        switch state {
        case .loading: stateName = "loading"
        case .notFound: stateName = "notFound"
        case .noAccess: stateName = "noAccess"
        case .empty: stateName = "empty"
        case .ready: stateName = "ready"
        case .failed(let detail): stateName = "failed (\(detail))"
        }
        return DiagnosticsReport.scanSummary(state: stateName, scan: scanResult, isAppRunning: isAppRunning)
    }
}

/// Builds the "report a bug" link. The diagnostics go through the clipboard, not the URL, so the link stays short.
public enum FeedbackLink {
    /// `base` is `mailto:` or `https:` (the `FEEDBACK_URL` build setting). Anything else, or empty, gives `nil`.
    public static func url(base: String, subject: String, body: String) -> URL? {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        guard lowered.hasPrefix("mailto:") || lowered.hasPrefix("https://") else { return nil }
        let separator = trimmed.contains("?") ? "&" : "?"
        return URL(string: trimmed + separator + "subject=" + encode(subject) + "&body=" + encode(body))
    }

    private static func encode(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
