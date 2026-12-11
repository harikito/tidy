import Foundation
import os

/// User-facing text of AppCore, looked up in the package's String Catalog (`Resources/Localizable.xcstrings`).
/// Keys are semantic (`panel.allClean.title`); arguments are interpolated, so `"size.freed \(text)"` is the key
/// `size.freed %@`. Nothing compared with the file system or written to the deletion journal goes through here.
enum L10n {
    /// A language fixed by tests (`ru`), so text comparisons do not depend on the language of the Mac running them.
    /// `nil` in the app: the system picks the language.
    private static let pinnedLanguage = OSAllocatedUnfairLock<String?>(initialState: nil)

    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: bundle)
    }

    /// Looks up text in one language of the catalog (`"ru"`, `"en"`) instead of the system language; `nil` undoes it.
    /// For tests: the app never calls it.
    static func pinLanguage(_ language: String?) {
        pinnedLanguage.withLock { $0 = language }
    }

    private static var bundle: Bundle {
        guard let language = pinnedLanguage.withLock({ $0 }),
              let path = Bundle.module.path(forResource: language, ofType: "lproj"),
              let localized = Bundle(path: path)
        else { return .module }
        return localized
    }
}
