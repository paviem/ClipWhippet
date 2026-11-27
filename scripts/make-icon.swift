// Draws the app icon and writes App/AppIcon.icns.
//   swift scripts/make-icon.swift
// A teal-to-blue rounded square with a white whippet (SF Symbol "dog.fill") over a
// clipboard-style text card. Re-run after changing the design; the .icns is committed.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS icon grid: the shape fills about 80% of the canvas.
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.shadowBlurRadius = s * 0.02
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.72, blue: 0.70, alpha: 1),
                        NSColor(srgbRed: 0.13, green: 0.36, blue: 0.85, alpha: 1)])!
        .draw(in: shape, angle: -70)

    // Text lines, as on a clipboard card, behind the dog.
    NSColor.white.withAlphaComponent(0.28).setFill()
    for (i, width) in [0.56, 0.44, 0.50].enumerated() {
        let line = NSRect(x: body.minX + body.width * 0.17,
                          y: body.minY + body.height * (0.15 + CGFloat(i) * 0.1),
                          width: body.width * width, height: body.height * 0.045)
        NSBezierPath(roundedRect: line, xRadius: line.height / 2, yRadius: line.height / 2).fill()
    }

    let config = NSImage.SymbolConfiguration(pointSize: s * 0.3, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let dog = NSImage(systemSymbolName: "dog.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let d = dog.size
        dog.draw(in: NSRect(x: body.midX - d.width / 2, y: body.minY + body.height * 0.38,
                            width: d.width, height: d.height))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

let output = root.appendingPathComponent("App/AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try task.run()
task.waitUntilExit()
guard task.terminationStatus == 0 else { fatalError("iconutil failed") }
let preview = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-preview.png")
try? FileManager.default.removeItem(at: preview)
try FileManager.default.copyItem(at: iconset.appendingPathComponent("icon_512x512@2x.png"), to: preview)
print("Wrote \(output.path)")
