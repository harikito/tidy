import Foundation

/// Strips personal data from diagnostic text before it leaves the app (clipboard, file on the desktop).
///
/// Order matters: e-mails first (they may contain the user name), then the home folder, then other
/// `/Users/<name>` and `/Volumes/<name>` paths, and last the bare user name as a whole word.
public struct DiagnosticsRedactor: Sendable {
    public static let emailPlaceholder = "<email>"
    public static let userPlaceholder = "<user>"
    public static let volumePlaceholder = "<volume>"

    private let homeDirectory: String
    private let names: [String]

    /// - Parameters:
    ///   - homeDirectory: absolute path of the home folder, replaced with `~`.
    ///   - userNames: account names (short and full); names shorter than 3 characters are ignored so ordinary
    ///     words are not mangled.
    public init(homeDirectory: String, userNames: [String] = []) {
        var home = homeDirectory
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        self.homeDirectory = home
        var seen = Set<String>()
        names = (userNames + [(home as NSString).lastPathComponent])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 3 && seen.insert($0.lowercased()).inserted }
            .sorted { $0.count > $1.count }  // "Ivan Petrov" must go before "Ivan"
    }

    /// The current user's real home folder and account names.
    public static func forCurrentUser() -> DiagnosticsRedactor {
        DiagnosticsRedactor(
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
            userNames: [NSUserName(), NSFullUserName()]
        )
    }

    public func redact(_ text: String) -> String {
        var result = text
        result = replace(#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+"#, in: result, with: Self.emailPlaceholder)
        if homeDirectory.count > 1 {
            let home = NSRegularExpression.escapedPattern(for: homeDirectory)
            result = replace(home + #"(?![A-Za-z0-9_.\-])"#, in: result, with: "~")
        }
        result = replace(#"/Users/(?!Shared(?![A-Za-z0-9_.\-]))[^/\s"'\\]+"#, in: result, with: "/Users/" + Self.userPlaceholder)
        result = replace(#"/Volumes/[^/\s"'\\]+"#, in: result, with: "/Volumes/" + Self.volumePlaceholder)
        for name in names {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            result = replace(#"(?<![\p{L}\p{N}_])"# + escaped + #"(?![\p{L}\p{N}_])"#, in: result, with: Self.userPlaceholder)
        }
        return result
    }

    private func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, options: [], range: range, withTemplate: NSRegularExpression.escapedTemplate(for: template)
        )
    }
}
