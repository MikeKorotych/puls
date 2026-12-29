import Foundation

/// Numbers the way they are written in the language of the interface.
public enum Format {
    public static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(Language.current.locale))
    }

    public static func percent(_ share: Double) -> String { number((share * 100).rounded()) + t("\u{00A0}%", "%") }

    public static func gigabytes(_ bytes: Double) -> Double { bytes / 1_073_741_824 }

    public static func size(_ bytes: Double) -> String {
        let value = gigabytes(bytes)
        return number(value, digits: value < 9.95 ? 1 : 0) + t("\u{00A0}ГБ", "\u{00A0}GB")
    }

    /// Speeds are counted in millions, as macOS and the providers do.
    public static func speed(_ bytes: Double) -> String {
        let mega = bytes / 1_000_000
        if mega >= 9.95 { return number(mega) + t("\u{00A0}МБ/с", "\u{00A0}MB/s") }
        if mega >= 0.9995 { return number(mega, digits: 1) + t("\u{00A0}МБ/с", "\u{00A0}MB/s") }
        return number((mega * 1000).rounded()) + t("\u{00A0}КБ/с", "\u{00A0}KB/s")
    }

    public static func processes(_ count: Int) -> String {
        guard Language.current == .ukrainian else { return "\(number(Double(count)))\u{00A0}\(count == 1 ? "process" : "processes")" }
        let last = count % 10, two = count % 100
        let word = (11...14).contains(two) ? "процесів" : last == 1 ? "процес" : (2...4).contains(last) ? "процеси" : "процесів"
        return "\(number(Double(count)))\u{00A0}\(word)"
    }

    /// "3 min", "2 h 10 min", "1 d 4 h", or only the first part.
    public static func duration(_ seconds: TimeInterval, parts count: Int = 2) -> String {
        let minutes = max(1, Int(seconds / 60)), hours = minutes / 60, days = hours / 24
        let parts = days > 0 ? [(days, t("д", "d")), (hours % 24, t("год", "h"))] : hours > 0 ? [(hours, t("год", "h")), (minutes % 60, t("хв", "min"))] : [(minutes, t("хв", "min"))]
        return parts.filter { $0.0 > 0 }.prefix(count).map { "\(number(Double($0.0)))\u{00A0}\($0.1)" }.joined(separator: " ")
    }

    /// "Google Chrome Helper (Renderer)" says no more than "Google Chrome".
    public static func processName(_ name: String) -> String {
        // Without a pattern: Swift would read it anew for every name, and that took longer than counting all the processes.
        let end = [" Helper", " ("].compactMap { name.range(of: $0)?.lowerBound }.min() ?? name.endIndex
        return end == name.startIndex ? name : String(name[..<end])
    }
}
