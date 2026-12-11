// Draws Clamped's app icon (1024×1024 PNG). Usage: swift scripts/make-icon.swift out.png
import AppKit

let px = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// macOS icon grid: 824 pt rounded square centred in 1024.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)
NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.47, blue: 0.43, alpha: 1),
           ending: NSColor(srgbRed: 0.04, green: 0.17, blue: 0.19, alpha: 1))!.draw(in: shape, angle: -90)

// A closed laptop (the lid down) with a small moon: "keeps working, sleeps when done".
let cfg = NSImage.SymbolConfiguration(pointSize: 400, weight: .medium).applying(.init(paletteColors: [.white]))
if let laptop = NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let s = laptop.size
    laptop.draw(in: NSRect(x: (Double(px) - s.width) / 2, y: (Double(px) - s.height) / 2 - 40, width: s.width, height: s.height))
}
let moonCfg = NSImage.SymbolConfiguration(pointSize: 150, weight: .semibold)
    .applying(.init(paletteColors: [NSColor(srgbRed: 1.0, green: 0.84, blue: 0.45, alpha: 1)]))
if let moon = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: nil)?.withSymbolConfiguration(moonCfg) {
    moon.draw(in: NSRect(x: 640, y: 640, width: moon.size.width, height: moon.size.height))
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
