import Foundation

/// Sizes the way Finder shows them (decimal units), with units and decimal separator from the catalog:
/// "512 KB", "5.2 MB" in English, "512 КБ", "5,2 МБ" in Russian.
public enum SizeFormatter {
    private static var units: [String] {
        [L10n.string("size.unit.kb"), L10n.string("size.unit.mb"), L10n.string("size.unit.gb"), L10n.string("size.unit.tb")]
    }

    public static func string(fromBytes bytes: Int64) -> String {
        guard bytes >= 1000 else { return L10n.string("size.bytes \(max(bytes, 0))") }
        let (value, unitIndex) = scaled(bytes)
        // One decimal below 10 (except for KB), whole numbers above.
        let number = value < 9.95 && unitIndex > 0 ? oneDecimal(value) : String(Int(value.rounded()))
        return "\(number) \(units[unitIndex])"
    }

    /// A part of `total` in the unit and precision of `total`, so a counter climbing to the total keeps one
    /// unit and one width: 312 МБ of 729 МБ → "312", unit "МБ"; 1,4 ГБ of 2,4 ГБ → "1,4".
    /// Returns the whole text, e.g. "312 МБ". Never above the total's own rounding.
    public static func string(fromBytes bytes: Int64, matching total: Int64) -> String {
        guard total >= 1000 else { return L10n.string("size.bytes \(max(bytes, 0))") }
        let (totalValue, unitIndex) = scaled(total)
        let divisor = pow(1000, Double(unitIndex + 1))
        let value = Double(min(max(bytes, 0), total)) / divisor
        let decimal = totalValue < 9.95 && unitIndex > 0
        let number = decimal ? oneDecimal(value) : String(Int(value.rounded()))
        return "\(number) \(units[unitIndex])"
    }

    /// Free disk space: from 10 ГБ up always one decimal ("153,4 ГБ"), so freeing a few hundred MB shows.
    public static func freeSpaceString(fromBytes bytes: Int64) -> String {
        guard bytes >= 10_000_000_000 else { return string(fromBytes: bytes) }
        let (value, unitIndex) = scaled(bytes)
        return "\(oneDecimal(value)) \(units[unitIndex])"
    }

    /// Text next to the menu bar icon: the size that can be freed ("7,0 ГБ"), or nothing when there is none.
    /// Below 1 МБ it stays empty, so the icon does not flicker with a few kilobytes of leftovers.
    public static func menuBarString(fromBytes bytes: Int64) -> String {
        bytes >= 1_000_000 ? string(fromBytes: bytes) : ""
    }

    /// Amount just freed, e.g. "+432 МБ".
    public static func freedString(fromBytes bytes: Int64) -> String { "+\(string(fromBytes: bytes))" }

    private static func scaled(_ bytes: Int64) -> (value: Double, unitIndex: Int) {
        var value = Double(bytes) / 1000
        var unitIndex = 0
        while value >= 999.5, unitIndex < units.count - 1 {
            value /= 1000
            unitIndex += 1
        }
        return (value, unitIndex)
    }

    private static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: L10n.string("size.decimalSeparator"))
    }
}

/// "не открывался N дн." based on the project's modification date.
public enum ProjectAgeFormatter {
    public static func string(lastModified: Date?, now: Date) -> String {
        guard let lastModified else { return L10n.string("project.age.unknown") }
        let days = Int(max(0, now.timeIntervalSince(lastModified)) / 86_400)
        return days == 0 ? L10n.string("project.age.today") : L10n.string("project.age.days \(days)")
    }
}
