import Foundation

/// User-facing text of AppCore, looked up in the package's String Catalog (`Resources/Localizable.xcstrings`).
/// Keys are semantic (`panel.allClean.title`); arguments are interpolated, so `"size.freed \(text)"` is the key
/// `size.freed %@`. Nothing compared with the file system or written to the deletion journal goes through here.
enum L10n {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: .module)
    }
}
