// Draws Resources/AppIcon.icns: a chip with a pulse inside. Usage: swift Tools/make-icon.swift
import AppKit

func picture(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let unit = CGFloat(pixels) / 1024
    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x * unit, y: y * unit, width: width * unit, height: height * unit), xRadius: radius * unit, yRadius: radius * unit)
    }
    let plate = box(100, 100, 824, 824, 186)
    NSGradient(starting: NSColor(srgbRed: 0.05, green: 0.11, blue: 0.21, alpha: 1), ending: NSColor(srgbRed: 0.10, green: 0.23, blue: 0.40, alpha: 1))!.draw(in: plate, angle: 90)
    let blue = NSColor(srgbRed: 0.45, green: 0.73, blue: 1.0, alpha: 1)
    // The chip and its legs.
    NSColor.white.withAlphaComponent(0.30).setFill()
    for at in [372.0, 482, 592] as [CGFloat] {
        for edge in [196.0, 772] as [CGFloat] {
            box(at, edge, 60, 56, 14).fill()
            box(edge, at, 56, 60, 14).fill()
        }
    }
    NSColor.white.withAlphaComponent(0.13).setFill()
    box(252, 252, 520, 520, 96).fill()
    // The pulse inside it.
    let pulse = NSBezierPath()
    for (index, point) in [(312, 512), (404, 512), (462, 652), (556, 372), (614, 512), (712, 512)].enumerated() {
        let place = NSPoint(x: CGFloat(point.0) * unit, y: CGFloat(point.1) * unit)
        index == 0 ? pulse.move(to: place) : pulse.line(to: place)
    }
    pulse.lineWidth = 52 * unit
    pulse.lineCapStyle = .round
    pulse.lineJoinStyle = .round
    blue.setStroke()
    pulse.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appending(path: "Puls-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try picture(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try picture(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let pack = Process()
pack.executableURL = URL(filePath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", set.path, "-o", root.appending(path: "Resources/AppIcon.icns").path]
try pack.run()
pack.waitUntilExit()
try FileManager.default.removeItem(at: set)
