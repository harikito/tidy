import Foundation
import os

/// User-facing text of AppCore, looked up in the package's String Catalog (`Resources/Localizable.xcstrings`).
/// Keys are semantic (`panel.allClean.title`); arguments are interpolated, so `"size.freed \(text)"` is the key
/// `size.freed %@`. Nothing compared with the file system or written to the deletion journal goes through here.
enum L10n {
    /// A language fixed by tests (`ru`), so text comparisons do not depend on the language of the Mac running them.
    /// `nil` in the app: the system picks the language.
    private static let pinned = OSAllocatedUnfairLock<Pinned?>(initialState: nil)

    /// The `.lproj` of the pinned language, looked up as a bundle of its own, and the locale for its plural rules.
    private struct Pinned: @unchecked Sendable {
        let bundle: Bundle
        let locale: Locale
    }

    static func string(_ key: String.LocalizationValue) -> String {
        guard let pinned = pinned.withLock({ $0 }) else { return String(localized: key, bundle: .module) }
        // Plural forms follow the locale, not the table: "5 дней" needs Russian rules, whatever this Mac uses.
        return String(localized: key, bundle: pinned.bundle, locale: pinned.locale)
    }

    /// Looks up text in one language of the catalog (`"ru"`, `"en"`) instead of the system language; `nil` undoes it.
    /// For tests: the app never calls it.
    static func pinLanguage(_ language: String?) {
        let value = language.flatMap { language in
            Bundle.module.path(forResource: language, ofType: "lproj")
                .flatMap(Bundle.init(path:))
                .map { Pinned(bundle: $0, locale: Locale(identifier: language)) }
        }
        pinned.withLock { $0 = value }
    }
}
