import Foundation
import XCTest
@testable import AppCore

/// The String Catalogs of AppCore and the app: a key without a Russian value, or a key used in code but missing
/// from its catalog, would show the user `panel.allClean.title` instead of text. Reads the catalog and source files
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

    func testEveryKeyHasATranslatedRussianValue() throws {
        for path in [Self.coreCatalog, Self.appCatalog] {
            let catalog = try Self.catalog(at: path)
            XCTAssertEqual(catalog.sourceLanguage, "en", path)
            XCTAssertFalse(catalog.values.isEmpty, path)
            for (key, value) in catalog.values {
                XCTAssertEqual(value.state, "translated", "\(path): \(key)")
                XCTAssertFalse(value.text?.isEmpty ?? true, "\(path): \(key) has no Russian value")
            }
        }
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
    }

    // MARK: - Helpers

    private struct Catalog {
        let sourceLanguage: String
        let values: [String: (state: String?, text: String?)]
    }

    private static func catalog(at path: String) throws -> Catalog {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent(path))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        var values: [String: (state: String?, text: String?)] = [:]
        for (key, entry) in strings {
            let unit = ((entry as? [String: Any])?["localizations"] as? [String: Any])
                .flatMap { $0["ru"] as? [String: Any] }
                .flatMap { $0["stringUnit"] as? [String: Any] }
            values[key] = (unit?["state"] as? String, unit?["value"] as? String)
        }
        return Catalog(sourceLanguage: json["sourceLanguage"] as? String ?? "", values: values)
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
