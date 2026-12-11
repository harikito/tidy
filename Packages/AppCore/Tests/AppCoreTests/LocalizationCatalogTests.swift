import Foundation
import XCTest
@testable import AppCore

/// The String Catalogs of AppCore and the app: a key without an English or Russian value, or a key used in code but
/// missing from its catalog, would show the user `panel.allClean.title` instead of text. Reads the catalog and source files
/// of this repository only; no user folder is touched.
final class LocalizationCatalogTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // AppCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // AppCore
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent()

    private static let coreCatalog = "Packages/AppCore/Sources/AppCore/Resources/Localizable.xcstrings"
    private static let appCatalog = "App/Resources/Localizable.xcstrings"

    func testEveryKeyHasTranslatedEnglishAndRussianValues() throws {
        for path in [Self.coreCatalog, Self.appCatalog] {
            let catalog = try Self.catalog(at: path)
            XCTAssertEqual(catalog.sourceLanguage, "en", path)
            XCTAssertFalse(catalog.values.isEmpty, path)
            for (key, languages) in catalog.values {
                for language in ["en", "ru"] {
                    let units = languages[language] ?? []
                    XCTAssertFalse(units.isEmpty, "\(path): \(key) has no \(language) value")
                    for unit in units {
                        XCTAssertEqual(unit.state, "translated", "\(path): \(key) [\(language)]")
                        XCTAssertFalse(unit.text?.isEmpty ?? true, "\(path): \(key) has an empty \(language) value")
                    }
                }
            }
        }
    }

    /// A plural variation must cover every form the language has, or some numbers fall back to `other`.
    func testPluralVariationsCoverEveryFormOfTheLanguage() throws {
        let forms = ["en": ["one", "other"], "ru": ["one", "few", "many", "other"]]
        var plurals = 0
        for path in [Self.coreCatalog, Self.appCatalog] {
            for (key, languages) in try Self.catalog(at: path).values {
                for (language, units) in languages {
                    let pluralForms = Set(units.compactMap(\.pluralForm))
                    guard !pluralForms.isEmpty else { continue }
                    plurals += 1
                    XCTAssertEqual(pluralForms, Set(forms[language] ?? []), "\(path): \(key) [\(language)]")
                }
            }
        }
        XCTAssertGreaterThan(plurals, 0)
    }

    func testEveryKeyUsedInAppCoreIsInItsCatalog() throws {
        let keys = try Set(Self.catalog(at: Self.coreCatalog).values.keys)
        let used = try Self.keys(in: "Packages/AppCore/Sources/AppCore", pattern: #"L10n\.string\("([^"]*)"#)
        XCTAssertFalse(used.isEmpty)
        for usage in used {
            XCTAssertTrue(Self.matches(usage, in: keys), "AppCore uses \(usage), missing from \(Self.coreCatalog)")
        }
    }

    func testEveryKeyUsedInTheAppIsInItsCatalog() throws {
        let keys = try Set(Self.catalog(at: Self.appCatalog).values.keys)
        // String(localized:) plus the SwiftUI initialisers that take a LocalizedStringKey literal.
        let calls = #"(?:String\(localized: |Text\(|Button\(|Toggle\(|\.help\("#
            + #"|\.accessibilityLabel\(|\.accessibilityValue\(|point\("[^"]*", )"#
        let used = try Self.keys(in: "App/Sources", pattern: calls + #""([a-z][A-Za-z0-9]*\.[^"]*)""#)
        XCTAssertFalse(used.isEmpty)
        for usage in used {
            XCTAssertTrue(Self.matches(usage, in: keys), "App uses \(usage), missing from \(Self.appCatalog)")
        }
    }

    func testAppCoreLooksUpRussianTextInItsBundle() {
        XCTAssertEqual(L10n.string("panel.allClean.title"), "Всё чисто")
        XCTAssertEqual(L10n.string("panel.confirm.short \("432 МБ")"), "Удалить 432 МБ?")
        XCTAssertEqual(L10n.string("panel.untouched \(3) \("1 ГБ")"), "Не трогаем: 3 · 1 ГБ")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 1_500_000_000), "1,5 ГБ")
        let line = L10n.string("diagnostics.scan.category \("prerender") \("safeToClear") \(2) \("1 МБ")")
        XCTAssertEqual(line, "- prerender: safeToClear, 2 файла, 1 МБ")
    }

    func testRussianPluralsPickTheRightForm() {
        let ages = [1, 2, 5, 11, 21, 22, 25].map { L10n.string("project.age.days \($0)") }
        XCTAssertEqual(ages, [
            "не открывался 1 день", "не открывался 2 дня", "не открывался 5 дней", "не открывался 11 дней",
            "не открывался 21 день", "не открывался 22 дня", "не открывался 25 дней",
        ])
        let files = [1, 3, 5].map { L10n.string("diagnostics.scan.category \("effect") \("safeToClear") \($0) \("1 МБ")") }
        XCTAssertEqual(files, [
            "- effect: safeToClear, 1 файл, 1 МБ", "- effect: safeToClear, 3 файла, 1 МБ",
            "- effect: safeToClear, 5 файлов, 1 МБ",
        ])
    }

    func testAppCoreLooksUpEnglishTextInItsBundle() {
        L10n.pinLanguage("en")
        defer { L10n.pinLanguage("ru") }
        XCTAssertEqual(L10n.string("panel.allClean.title"), "All Clean")
        XCTAssertEqual(L10n.string("panel.confirm.short \("432 MB")"), "Delete 432 MB?")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 1_500_000_000), "1.5 GB")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 512), "512 B")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 512_000), "512 KB")
        XCTAssertEqual(L10n.string("project.age.days \(1)"), "not opened for 1 day")
        XCTAssertEqual(L10n.string("project.age.days \(5)"), "not opened for 5 days")
        XCTAssertEqual(L10n.string("panel.untouched \(1) \("1 GB")"), "Protected: 1 item · 1 GB")
        XCTAssertEqual(L10n.string("cleaning.skipped \(3) \("12 MB")"), "Skipped 3 items · 12 MB: in use or unavailable")
        XCTAssertEqual(L10n.string("panel.confirm.long \("1 GB") \(1)"), "Delete 1 GB? You’ll have 1 second to undo.")
        XCTAssertEqual(L10n.string("panel.confirm.long \("1 GB") \(5)"), "Delete 1 GB? You’ll have 5 seconds to undo.")
        let line = L10n.string("diagnostics.scan.category \("prerender") \("safeToClear") \(1) \("1 MB")")
        XCTAssertEqual(line, "- prerender: safeToClear, 1 file, 1 MB")
    }

    // MARK: - Helpers

    private struct Catalog {
        let sourceLanguage: String
        /// Every text of a key per language: the plain value, or each plural form (also inside substitutions).
        let values: [String: [String: [TextUnit]]]
    }

    private struct TextUnit {
        let state: String?
        let text: String?
        let pluralForm: String?
    }

    private static func catalog(at path: String) throws -> Catalog {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent(path))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        var values: [String: [String: [TextUnit]]] = [:]
        for (key, entry) in strings {
            let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            values[key] = localizations.mapValues { units(in: $0 as? [String: Any] ?? [:]) }
        }
        return Catalog(sourceLanguage: json["sourceLanguage"] as? String ?? "", values: values)
    }

    private static func units(in localization: [String: Any], pluralForm: String? = nil) -> [TextUnit] {
        var found: [TextUnit] = []
        if let unit = localization["stringUnit"] as? [String: Any] {
            found.append(TextUnit(state: unit["state"] as? String, text: unit["value"] as? String, pluralForm: pluralForm))
        }
        let plural = (localization["variations"] as? [String: Any])?["plural"] as? [String: Any] ?? [:]
        for (form, variant) in plural {
            found += units(in: variant as? [String: Any] ?? [:], pluralForm: form)
        }
        for substitution in (localization["substitutions"] as? [String: Any] ?? [:]).values {
            found += units(in: substitution as? [String: Any] ?? [:])
        }
        return found
    }

    /// The literal text of each key as written in code, interpolations included (`panel.cleanable \(x)`).
    private static func keys(in folder: String, pattern: String) throws -> Set<String> {
        let regex = try NSRegularExpression(pattern: pattern)
        let root = repoRoot.appendingPathComponent(folder)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && !$0.lastPathComponent.hasPrefix("Debug") } ?? []
        var found: Set<String> = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let keyRange = Range(match.range(at: 1), in: text) else { continue }
                found.insert(String(text[keyRange]))
            }
        }
        return found
    }

    /// `panel.cleanable \(x)` in code is the catalog key `panel.cleanable %@` (or `%lld`): compare the name and
    /// the number of arguments.
    private static func matches(_ usage: String, in keys: Set<String>) -> Bool {
        let name = usage.split(separator: " ", maxSplits: 1).first.map(String.init) ?? usage
        let arguments = usage.components(separatedBy: "\\(").count - 1
        return keys.contains { key in
            let parts = key.split(separator: " ")
            return parts.first.map(String.init) == name && parts.count - 1 == arguments
        }
    }
}
