// Draws the app icon and writes Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func color(_ hex: Int) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
    func rounded(_ r: CGRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }

    NSGradient(starting: color(0x2B3340), ending: color(0x12161D))!.draw(in: rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 186), angle: -90)
    // Three stacked trays, each holding one kind of clip.
    for (i, hex) in [0xF59E2E, 0x2FB8AC, 0xE8584F].enumerated() {
        let y = 640 - CGFloat(i) * 190
        color(0x3A4453).setFill()
        rounded(CGRect(x: 212, y: y - 20, width: 600, height: 150), 34).fill()
        let width: CGFloat = [430, 300, 370][i]
        color(hex).setFill()
        rounded(CGRect(x: 236, y: y + 4, width: width, height: 102), 20).fill()
        // Sprocket holes mark it as film.
        color(0x12161D).withAlphaComponent(0.55).setFill()
        var x: CGFloat = 262
        while x + 26 < 236 + width - 12 {
            rounded(CGRect(x: x, y: y + 16, width: 24, height: 15), 5).fill()
            rounded(CGRect(x: x, y: y + 79, width: 24, height: 15), 5).fill()
            x += 48
        }
    }
    return rep.representation(using: .png, properties: [:])!
}
let set = FileManager.default.temporaryDirectory.appending(path: "ReelSort-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: set.appending(path: "icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: set.appending(path: "icon_\(s)x\(s)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
exit(p.terminationStatus)
