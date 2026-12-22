// Draws the Media Kit icon and writes Resources/AppIcon.icns.
// Run: swift scripts/make-icon.swift   (from the project folder)
//
// The design: a film frame with a download arrow, cut out of a white card
// on a warm-to-violet gradient (photo, video and download in one mark).
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

let gradient = CGGradient(
    colorsSpace: space,
    colors: [color(0xFF7A45), color(0xF2416B), color(0x7B3FF2)] as CFArray,
    locations: [0, 0.45, 1]
)!

func fillGradient(_ ctx: CGContext, clip path: CGPath, in rect: CGRect) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()
}

func draw() -> CGImage {
    let ctx = CGContext(
        data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    // macOS icon grid: an 824 pt body centered in 1024, with a soft shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.28))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(0xF2416B))
    ctx.fillPath()
    ctx.restoreGState()
    fillGradient(ctx, clip: bodyPath, in: body)

    // A light sheen on the top half.
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let sheen = CGGradient(
        colorsSpace: space,
        colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: body.maxY), end: CGPoint(x: 512, y: 520), options: [])
    ctx.restoreGState()

    // The white card (a film frame).
    let card = CGRect(x: 232, y: 262, width: 560, height: 500)
    let cardPath = CGPath(roundedRect: card, cornerWidth: 72, cornerHeight: 72, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x3A0A5A, 0.30))
    ctx.addPath(cardPath)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    // Sprocket holes down both sides, cut out in the gradient.
    let holes = CGMutablePath()
    let holeW: CGFloat = 40, holeH: CGFloat = 52
    for row in 0..<5 {
        let y = card.minY + 46 + CGFloat(row) * 88
        for x in [card.minX + 34, card.maxX - 34 - holeW] {
            holes.addRoundedRect(in: CGRect(x: x, y: y, width: holeW, height: holeH), cornerWidth: 12, cornerHeight: 12)
        }
    }
    fillGradient(ctx, clip: holes, in: body)

    // Download arrow over a tray line, also cut out in the gradient.
    // Each piece is filled on its own: overlapping subpaths in one clip
    // would cancel out where they meet.
    let cx: CGFloat = 512
    let shaft = CGPath(
        roundedRect: CGRect(x: cx - 34, y: 490, width: 68, height: 194), cornerWidth: 30, cornerHeight: 30, transform: nil
    )
    let head = CGMutablePath()
    head.move(to: CGPoint(x: cx - 128, y: 520))
    head.addLine(to: CGPoint(x: cx + 128, y: 520))
    head.addLine(to: CGPoint(x: cx, y: 386))
    head.closeSubpath()
    let tray = CGPath(
        roundedRect: CGRect(x: cx - 150, y: 318, width: 300, height: 40), cornerWidth: 20, cornerHeight: 20, transform: nil
    )
    for piece in [shaft, head, tray] { fillGradient(ctx, clip: piece, in: body) }

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, pixels: Int, to url: URL) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    NSImage(cgImage: image, size: NSSize(width: size, height: size))
        .draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let image = draw()
let fm = FileManager.default
let iconset = URL(fileURLWithPath: "build/AppIcon.iconset", isDirectory: true)
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    writePNG(image, pixels: points, to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(image, pixels: points * 2, to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
writePNG(image, pixels: 1024, to: URL(fileURLWithPath: "build/AppIcon-1024.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
