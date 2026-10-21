import Foundation

/// Sizes the way Finder shows them (decimal units), in Russian: "512 КБ", "5,2 МБ", "1,5 ГБ".
public enum SizeFormatter {
    private static let units = ["КБ", "МБ", "ГБ", "ТБ"]

    public static func string(fromBytes bytes: Int64) -> String {
        guard bytes >= 1000 else { return "\(max(bytes, 0)) Б" }
        var value = Double(bytes) / 1000
        var unitIndex = 0
        while value >= 999.5, unitIndex < units.count - 1 {
            value /= 1000
            unitIndex += 1
        }
        // One decimal below 10 (except for KB), whole numbers above.
        let number = value < 9.95 && unitIndex > 0
            ? String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
            : String(Int(value.rounded()))
        return "\(number) \(units[unitIndex])"
    }
}

/// "не открывался N дн." based on the project's modification date.
public enum ProjectAgeFormatter {
    public static func string(lastModified: Date?, now: Date) -> String {
        guard let lastModified else { return "дата неизвестна" }
        let days = Int(max(0, now.timeIntervalSince(lastModified)) / 86_400)
        return days == 0 ? "открывался сегодня" : "не открывался \(days) дн."
    }
}
