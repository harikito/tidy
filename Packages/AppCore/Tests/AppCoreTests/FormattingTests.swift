import XCTest
@testable import AppCore

final class FormattingTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    func testSizesUseDecimalUnitsAndRussianLabels() {
        let cases: [(Int64, String)] = [
            (0, "0 Б"),
            (999, "999 Б"),
            (1_500, "2 КБ"),
            (512_000, "512 КБ"),
            (999_600, "1,0 МБ"),
            (5_240_000, "5,2 МБ"),
            (9_960_000, "10 МБ"),
            (412_300_000, "412 МБ"),
            (1_500_000_000, "1,5 ГБ"),
            (250_000_000_000, "250 ГБ"),
            (2_000_000_000_000, "2,0 ТБ"),
        ]
        for (bytes, expected) in cases {
            XCTAssertEqual(SizeFormatter.string(fromBytes: bytes), expected, "\(bytes)")
        }
    }

    func testNegativeSizeIsShownAsZero() {
        XCTAssertEqual(SizeFormatter.string(fromBytes: -5), "0 Б")
    }

    func testProjectAge() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        XCTAssertEqual(ProjectAgeFormatter.string(lastModified: now.addingTimeInterval(-3.5 * day), now: now), "не открывался 3 дня")
        XCTAssertEqual(ProjectAgeFormatter.string(lastModified: now.addingTimeInterval(-1 * day), now: now), "не открывался 1 день")
        XCTAssertEqual(ProjectAgeFormatter.string(lastModified: now.addingTimeInterval(-7_200), now: now), "открывался сегодня")
        XCTAssertEqual(ProjectAgeFormatter.string(lastModified: now.addingTimeInterval(3_600), now: now), "открывался сегодня")
        XCTAssertEqual(ProjectAgeFormatter.string(lastModified: nil, now: now), "дата неизвестна")
    }

    func testDiskSpaceTextAndFraction() {
        let disk = DiskSpace(availableBytes: 250_000_000_000, totalBytes: 1_000_000_000_000)
        XCTAssertEqual(disk.text, "Свободно 250,0 ГБ из 1,0 ТБ")
        XCTAssertEqual(disk.shortText, "250,0 ГБ свободно")
        XCTAssertEqual(disk.usedFraction, 0.75, accuracy: 0.0001)
        XCTAssertEqual(DiskSpace(availableBytes: 5, totalBytes: 0).usedFraction, 0)
    }

    func testFreeSpaceHasTenthsFrom10GB() {
        let cases: [(Int64, String)] = [
            (153_400_000_000, "153,4 ГБ"),
            (153_832_000_000, "153,8 ГБ"),
            (10_000_000_000, "10,0 ГБ"),
            (9_960_000_000, "10 ГБ"),
            (5_240_000_000, "5,2 ГБ"),
            (412_300_000, "412 МБ"),
            (999_960_000_000, "1,0 ТБ"),
            (1_234_000_000_000, "1,2 ТБ"),
            (-1, "0 Б"),
        ]
        for (bytes, expected) in cases {
            XCTAssertEqual(SizeFormatter.freeSpaceString(fromBytes: bytes), expected, "\(bytes)")
        }
    }

    func testFreeingAFewHundredMBChangesTheFreeSpaceText() {
        let before = SizeFormatter.freeSpaceString(fromBytes: 153_400_000_000)
        let after = SizeFormatter.freeSpaceString(fromBytes: 153_400_000_000 + 432_000_000)
        XCTAssertEqual(after, "153,8 ГБ")
        XCTAssertNotEqual(before, after)
    }

    func testFreedAmountText() {
        XCTAssertEqual(SizeFormatter.freedString(fromBytes: 432_000_000), "+432 МБ")
        XCTAssertEqual(SizeFormatter.freedString(fromBytes: 1_500_000_000), "+1,5 ГБ")
        XCTAssertEqual(FreedNotice(bytes: 2_400_000).text, "+2,4 МБ")
    }

    func testUndoBannerTexts() {
        let banner = UndoBanner(freedBytes: 412_300_000, secondsRemaining: 4)
        XCTAssertEqual(banner.text, "Освобождено 412 МБ")
        XCTAssertEqual(banner.undoButtonTitle, "Отменить (4 с)")
    }

    @MainActor
    func testWholeSecondsRoundsUp() {
        XCTAssertEqual(CleaningViewModel.wholeSeconds(.seconds(5)), 5)
        XCTAssertEqual(CleaningViewModel.wholeSeconds(.milliseconds(4_200)), 5)
        XCTAssertEqual(CleaningViewModel.wholeSeconds(.milliseconds(300)), 1)
        XCTAssertEqual(CleaningViewModel.wholeSeconds(.zero), 0)
    }

    func testMenuBarTitleShowsOnlyMeaningfulAmounts() {
        XCTAssertEqual(SizeFormatter.menuBarString(fromBytes: 0), "")
        XCTAssertEqual(SizeFormatter.menuBarString(fromBytes: 999_999), "")
        XCTAssertEqual(SizeFormatter.menuBarString(fromBytes: 96_800_000), "97 МБ")
        XCTAssertEqual(SizeFormatter.menuBarString(fromBytes: 7_028_080_640), "7,0 ГБ")
    }
}
