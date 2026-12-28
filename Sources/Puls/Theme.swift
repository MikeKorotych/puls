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

/// One green for what the programs do, greys for the rest, and amber only when something is wrong.
enum Theme {
    static let accent = Color(nsColor: adaptive(0x1C856B, 0x54CCA8))
    static let deep = Color(nsColor: adaptive(0x0D4F3F, 0x2E8A70))
    /// The one main button on a card: white text has to be readable on it.
    static let action = Color(nsColor: adaptive(0x1C856B, 0x1C856B))
    static let grey = Color(nsColor: adaptive(0x7C838D, 0x80868F))
    static let greyer = Color(nsColor: adaptive(0x979EA8, 0x666C75))
    static let greyest = Color(nsColor: adaptive(0xB3B9C1, 0x50555D))
    static let amber = adaptive(0x8A5600, 0xF5BA52)
    static let warning = Color(nsColor: amber)
    static let warningFill = Color(nsColor: adaptive(0xD08A12, 0xE0A23A))
    static let quiet = veil(0.70, 0.68)
    static let faint = veil(0.075, 0.085)
    static let hair = veil(0.10, 0.10)
    /// Under a card and under a switch, and the chosen part of a switch.
    static let plate = veil(0.06, 0.09)
    static let track = veil(0.10, 0.13)
    static let thumb = Color(nsColor: NSColor(name: nil) { NSColor(white: 1, alpha: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.24 : 0.95) })
    /// A thin line that has to be seen on any colour: the edge of the memory, the ring of the keyboard.
    static let tick = veil(0.62, 0.85)

    /// How things on the panel unfold and fold back.
    static let unfolding = Animation.spring(duration: 0.42, bounce: 0)
}

/// The code is open, and a star helps others find it.
enum Project {
    static let url = URL(string: "https://github.com/MikeKorotych/puls")!
    static let releases = URL(string: "https://github.com/MikeKorotych/puls/releases/latest")!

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
    /// What is known about the simulators, also about those that are off by now: a farewell still calls them by name.
    @MainActor static var simulators: [String: Simulator] = [:]

    var isSimulated: Bool { switch self { case .simulators, .simulator: true; default: false } }

    @MainActor var name: String {
        switch self {
        case .macOS: return t("macOS і ядро", "macOS and the kernel")
        case .simulators: return t("Симулятори iOS", "iOS simulators")
        case .tool(let name): return name
        case .simulator(let id):
            guard let simulator = Self.simulators[id] else { return "iOS" }
            guard let app = simulator.app else { return simulator.device }
            return SimulatedApp.of(app).name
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
        if case .simulator(let id) = self { return Self.simulators[id]?.app.flatMap { SimulatedApp.of($0).icon } }
        let path: String? = switch self {
        case .app(let path): path
        case .simulators: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iphonesimulator")?.path
        case .tool, .macOS, .simulator: nil
        }
        guard let path else { return nil }
        if let icon = Self.icons[self] { return icon }
        // A link to an app has a little arrow on its icon.
        let icon = NSWorkspace.shared.icon(forFile: URL(filePath: path).resolvingSymlinksInPath().path)
        Self.icons[self] = icon
        return icon
    }
}

/// An app made for a phone. The Finder knows neither its name nor its icon.
@MainActor
private struct SimulatedApp {
    let name: String, icon: NSImage?
    private static var known: [String: SimulatedApp] = [:]

    static func of(_ path: String) -> SimulatedApp {
        if let app = known[path] { return app }
        let app = SimulatedApp(path)
        known[path] = app
        return app
    }

    private init(_ path: String) {
        // On the invented Mac these are the apps of a real one.
        if FileManager.default.fileExists(atPath: path + "/Contents") {
            (name, icon) = (Owner.app(path: path).name, Owner.app(path: path).icon)
            return
        }
        let info = NSDictionary(contentsOfFile: path + "/Info.plist"), icons = info?["CFBundleIcons"] as? [String: Any]
        name = info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let files = (icons?["CFBundlePrimaryIcon"] as? [String: Any])?["CFBundleIconFiles"] as? [String] ?? []
        let square = files.reversed().lazy.flatMap { file in ["@3x", "@2x", ""].map { "\(path)/\(file)\($0).png" } }.compactMap { NSImage(contentsOfFile: $0) }.first
        // The picture is square, the corners are rounded by the phone, and the icons of the Mac have a margin.
        icon = square.map { square in
            NSImage(size: NSSize(width: 256, height: 256), flipped: false) { frame in
                let place = frame.insetBy(dx: 24, dy: 24)
                NSBezierPath(roundedRect: place, xRadius: 47, yRadius: 47).addClip()
                square.draw(in: place)
                return true
            }
        }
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
        case .simulators, .simulator: "iphone"
        case nil: "square.grid.2x2"
        default: "terminal"
        }
    }
}
