import Foundation

/// Numbers the way they are written in Ukrainian.
public enum Format {
    private static let locale = Locale(identifier: "uk_UA")

    public static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    public static func percent(_ share: Double) -> String { number((share * 100).rounded()) + "\u{00A0}%" }

    public static func gigabytes(_ bytes: Double) -> Double { bytes / 1_073_741_824 }

    public static func size(_ bytes: Double) -> String {
        let value = gigabytes(bytes)
        return number(value, digits: value < 9.95 ? 1 : 0) + "\u{00A0}ГБ"
    }

    /// Speeds are counted in millions, as macOS and the providers do.
    public static func speed(_ bytes: Double) -> String {
        let mega = bytes / 1_000_000
        if mega >= 9.95 { return number(mega) + "\u{00A0}МБ/с" }
        if mega >= 0.9995 { return number(mega, digits: 1) + "\u{00A0}МБ/с" }
        return number((mega * 1000).rounded()) + "\u{00A0}КБ/с"
    }

    public static func processes(_ count: Int) -> String {
        let last = count % 10, two = count % 100
        let word = (11...14).contains(two) ? "процесів" : last == 1 ? "процес" : (2...4).contains(last) ? "процеси" : "процесів"
        return "\(number(Double(count)))\u{00A0}\(word)"
    }

    /// "Google Chrome Helper (Renderer)" says no more than "Google Chrome".
    public static func processName(_ name: String) -> String {
        let short = name.replacing(#/ Helper.*| \(.*\)/#, with: "")
        return short.isEmpty ? name : short
    }
}
