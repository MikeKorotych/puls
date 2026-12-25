import AppKit
import PulsCore
import SwiftUI

/// A colour for each appearance, written the way designers write it.
private func adaptive(_ light: UInt32, _ dark: UInt32) -> NSColor {
    func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) }
}

private func veil(_ light: CGFloat, _ dark: CGFloat) -> Color {
    Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: dark) : NSColor(white: 0, alpha: light) })
}

/// One blue for what the programs do, greys for the rest, and amber only when something is wrong.
enum Theme {
    static let accent = Color(nsColor: adaptive(0x1F6FD0, 0x5BA3F3))
    static let deep = Color(nsColor: adaptive(0x0F4386, 0x3E7AC2))
    static let grey = Color(nsColor: adaptive(0x7C838D, 0x80868F))
    static let greyer = Color(nsColor: adaptive(0x979EA8, 0x666C75))
    static let greyest = Color(nsColor: adaptive(0xB3B9C1, 0x50555D))
    static let amber = adaptive(0x8A5600, 0xF5BA52)
    static let warning = Color(nsColor: amber)
    static let warningFill = Color(nsColor: adaptive(0xD08A12, 0xE0A23A))
    static let quiet = veil(0.70, 0.68)
    static let faint = veil(0.075, 0.085)
    static let hair = veil(0.10, 0.10)
}

/// The code is open, and a star helps others find it.
enum Project {
    static let url = URL(string: "https://github.com/MikeKorotych/puls")!

    @MainActor static let mark: NSImage = {
        let image = Bundle.main.url(forResource: "github", withExtension: "svg", subdirectory: "icons").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "star", accessibilityDescription: nil)!
        image.isTemplate = true
        return image
    }()
}

extension Owner {
    @MainActor private static var names: [Owner: String] = [:]
    @MainActor private static var icons: [Owner: NSImage] = [:]

    @MainActor var name: String {
        switch self {
        case .macOS: return t("macOS і ядро", "macOS and the kernel")
        case .simulators: return t("Симулятори iOS", "iOS simulators")
        case .tool(let name): return name
        case .app(let path):
            if let name = Self.names[self] { return name }
            let shown = FileManager.default.displayName(atPath: path)
            let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
            Self.names[self] = name
            return name
        }
    }

    /// `nil` when there is no app behind it.
    @MainActor var icon: NSImage? {
        let path: String? = switch self {
        case .app(let path): path
        case .simulators: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iphonesimulator")?.path
        case .tool, .macOS: nil
        }
        guard let path else { return nil }
        if let icon = Self.icons[self] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        Self.icons[self] = icon
        return icon
    }
}

/// The app's icon, or a plain sign for what has none.
struct OwnerIcon: View {
    let owner: Owner?
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let icon = owner?.icon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: symbol).resizable().scaledToFit().foregroundStyle(Theme.quiet).padding(size * 0.12)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }

    private var symbol: String {
        switch owner {
        case .macOS: "gearshape"
        case .simulators: "iphone"
        case nil: "square.grid.2x2"
        default: "terminal"
        }
    }
}
