import XCTest
@testable import AppCore

final class DiagnosticsRedactorTests: XCTestCase {
    private let redactor = DiagnosticsRedactor(homeDirectory: "/Users/ivan", userNames: ["ivan", "Ivan Petrov"])

    func testHomeFolderBecomesTilde() {
        XCTAssertEqual(redactor.redact("/Users/ivan/Library/Caches/x"), "~/Library/Caches/x")
        XCTAssertEqual(redactor.redact("path=/Users/ivan"), "path=~")
    }

    func testTrailingSlashOnHomeIsIgnored() {
        let trailing = DiagnosticsRedactor(homeDirectory: "/Users/ivan/")
        XCTAssertEqual(trailing.redact("/Users/ivan/Movies"), "~/Movies")
    }

    func testSimilarFolderNameIsNotTreatedAsHome() {
        XCTAssertEqual(redactor.redact("/Users/ivan2/Movies"), "/Users/<user>/Movies")
    }

    func testOtherUsersAreHiddenButSharedStays() {
        XCTAssertEqual(redactor.redact("/Users/maria/Desktop"), "/Users/<user>/Desktop")
        XCTAssertEqual(redactor.redact("/Users/Shared/x"), "/Users/Shared/x")
    }

    func testEmailsAreReplaced() {
        XCTAssertEqual(
            redactor.redact("write to ivan.petrov+tag@mail.example.com or a_b@x.io now"),
            "write to <email> or <email> now"
        )
    }

    func testUserNameAsWholeWordOnly() {
        XCTAssertEqual(redactor.redact("Ivan's MacBook, ivan"), "<user>'s MacBook, <user>")
        XCTAssertEqual(redactor.redact("Ivan Petrov owns it"), "<user> owns it")
        XCTAssertEqual(redactor.redact("divan ivanhoe"), "divan ivanhoe")
    }

    func testShortNamesAreNotRedactedAsWords() {
        let short = DiagnosticsRedactor(homeDirectory: "/Users/al", userNames: ["al"])
        XCTAssertEqual(short.redact("al total all"), "al total all")
        XCTAssertEqual(short.redact("/Users/al/x"), "~/x")
    }

    func testVolumeNamesAreHidden() {
        XCTAssertEqual(redactor.redact("/Volumes/Ivan SSD/Cache"), "/Volumes/<volume> SSD/Cache")
    }

    func testJournalLineIsRedacted() {
        let line = #"{"operation":"stage","paths":["/Users/ivan/Library/Application Support/CapCut/User Data/Cache/effect"]}"#
        let out = redactor.redact(line)
        XCTAssertFalse(out.contains("ivan"))
        XCTAssertTrue(out.contains("~/Library/Application Support/CapCut"))
    }

    func testTextWithoutPersonalDataIsUnchanged() {
        let text = "macOS 14.5, MacBookPro18,3, ru-RU"
        XCTAssertEqual(redactor.redact(text), text)
    }

    func testTemplateCharactersInPlaceholdersAreLiteral() {
        XCTAssertEqual(redactor.redact("a@b.co"), "<email>")
    }
}

final class DiagnosticsReportTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private func snapshot(journal: [String] = []) -> DiagnosticsSnapshot {
        DiagnosticsSnapshot(
            appName: "App", appVersion: "0.1.0", appBuild: "1", macOSVersion: "14.5", macModel: "Mac14,2",
            language: "ru-RU", settings: ["hapticsEnabled": "true", "showNotchPanel": "false"],
            scanSummary: "Состояние: ready", journalLines: journal, generatedAt: Date(timeIntervalSince1970: 0)
        )
    }

    func testReportContainsAllSections() {
        let text = DiagnosticsReport.render(snapshot(), redactor: DiagnosticsRedactor(homeDirectory: "/Users/ivan"))
        for expected in ["0.1.0 (1)", "macOS: 14.5", "Mac14,2", "ru-RU", "hapticsEnabled: true", "Состояние: ready", "(пусто)"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
    }

    func testSettingsAreSorted() {
        let text = DiagnosticsReport.render(snapshot(), redactor: DiagnosticsRedactor(homeDirectory: "/Users/ivan"))
        let first = text.range(of: "hapticsEnabled")?.lowerBound
        let second = text.range(of: "showNotchPanel")?.lowerBound
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        if let first, let second { XCTAssertLessThan(first, second) }
    }

    func testOnlyLastFiftyJournalLinesAreKept() {
        let lines = (1...80).map { "line\($0)" }
        let text = DiagnosticsReport.render(snapshot(journal: lines), redactor: DiagnosticsRedactor(homeDirectory: "/Users/ivan"))
        XCTAssertFalse(text.contains("line30\n"))
        XCTAssertTrue(text.contains("line31\n"))
        XCTAssertTrue(text.contains("line80\n"))
    }

    func testWholeReportIsRedacted() {
        var snap = snapshot(journal: [#"{"paths":["/Users/ivan/Library/x"],"detail":"ivan@mail.com"}"#])
        snap.scanSummary = "- /Users/ivan/Movies"
        let text = DiagnosticsReport.render(snap, redactor: DiagnosticsRedactor(homeDirectory: "/Users/ivan", userNames: ["ivan"]))
        XCTAssertFalse(text.contains("ivan"))
        XCTAssertTrue(text.contains("~/Library/x"))
        XCTAssertTrue(text.contains("<email>"))
    }

    func testScanSummaryHasNoProjectNames() {
        let category = CacheCategory(
            url: URL(fileURLWithPath: "/tmp/c/effect"), name: "effect", allocatedBytes: 5_240_000, fileCount: 3,
            safety: .safeToClear, summary: ""
        )
        let project = ProjectInfo(name: "Secret Wedding Film", url: URL(fileURLWithPath: "/tmp/p"), lastModified: nil, allocatedBytes: 1)
        let text = DiagnosticsReport.scanSummary(
            state: "ready", scan: ProviderScan(categories: [category], projects: [project]), isAppRunning: true
        )
        XCTAssertTrue(text.contains("Проектов найдено: 1"))
        XCTAssertTrue(text.contains("effect: 5,2 МБ"))
        XCTAssertTrue(text.contains("запущено: да"))
        XCTAssertFalse(text.contains("Secret"))
    }

    func testScanSummaryWithoutScan() {
        XCTAssertTrue(DiagnosticsReport.scanSummary(state: "loading", scan: nil, isAppRunning: false).contains("нет данных"))
    }
}

final class JournalTailTests: XCTestCase {
    private func makeJournal() throws -> DeletionJournal {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return DeletionJournal(fileURL: dir.appendingPathComponent("deletions.jsonl"))
    }

    func testMissingJournalGivesNoLines() throws {
        XCTAssertEqual(try makeJournal().recentLines(), [])
    }

    func testReturnsLastLinesInOrder() throws {
        let journal = try makeJournal()
        for index in 1...5 { journal.record(.init(operation: .plan, location: "loc\(index)")) }
        let lines = journal.recentLines(3)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].contains("loc3"))
        XCTAssertTrue(lines[2].contains("loc5"))
    }

    func testHugeJournalIsReadFromTheTailOnly() throws {
        let journal = try makeJournal()
        let filler = String(repeating: "x", count: 1000)
        let body = (1...2000).map { "{\"n\":\($0),\"f\":\"\(filler)\"}" }.joined(separator: "\n") + "\n"
        try body.write(to: journal.fileURL, atomically: true, encoding: .utf8)
        let lines = journal.recentLines(50)
        XCTAssertEqual(lines.count, 50)
        XCTAssertTrue(lines[49].hasPrefix("{\"n\":2000,"))
        XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("{") && $0.hasSuffix("}") })
    }
}

final class FeedbackLinkTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    func testMailtoWithEncodedSubjectAndBody() throws {
        let url = try XCTUnwrap(FeedbackLink.url(base: "mailto:a@b.co", subject: "Ошибка & сбой", body: "line1\nline2+3"))
        let text = url.absoluteString
        XCTAssertTrue(text.hasPrefix("mailto:a@b.co?subject="))
        XCTAssertTrue(text.contains("%26"))
        XCTAssertTrue(text.contains("line1%0Aline2%2B3"))
        XCTAssertFalse(text.contains(" "))
    }

    func testHttpsBaseWithQueryUsesAmpersand() throws {
        let url = try XCTUnwrap(FeedbackLink.url(base: "https://example.com/form?x=1", subject: "s", body: "b"))
        XCTAssertEqual(url.absoluteString, "https://example.com/form?x=1&subject=s&body=b")
    }

    func testUnsupportedOrEmptyBaseGivesNil() {
        XCTAssertNil(FeedbackLink.url(base: "", subject: "s", body: "b"))
        XCTAssertNil(FeedbackLink.url(base: "javascript:alert(1)", subject: "s", body: "b"))
        XCTAssertNil(FeedbackLink.url(base: "file:///etc/passwd", subject: "s", body: "b"))
        XCTAssertNil(FeedbackLink.url(base: "http://insecure.example", subject: "s", body: "b"))
    }
}
