#!/usr/bin/env swift
// Draws the TypTop app icon (a happy Markdown page wearing a top hat) and writes Support/AppIcon.icns.
//   swift Support/make-icon.swift
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let navy = rgb(0x2D2A4A)
let coral = rgb(0xFF5E7E)

func sparkle(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ alpha: CGFloat) {
    let p = CGMutablePath()
    let k = r * 0.22
    p.move(to: CGPoint(x: c.x, y: c.y - r))
    p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
    p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
    ctx.addPath(p)
    ctx.setFillColor(rgb(0xFFFFFF, alpha))
    ctx.fillPath()
}

/// Draws on a 1024×1024 canvas with a top-left origin.
func drawIcon(_ ctx: CGContext) {
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)

    // Background squircle (macOS icon grid: 824pt tile inset 100pt).
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: rgb(0x000000, 0.28))
    ctx.addPath(tilePath)
    ctx.setFillColor(coral)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [rgb(0xFFC94A), rgb(0xFF8A5B), rgb(0xFF5E7E)] as CFArray,
                        locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 250, y: 100), end: CGPoint(x: 774, y: 924),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Soft glossy glow in the upper-left.
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [rgb(0xFFFFFF, 0.35), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 300, y: 250), startRadius: 0,
                           endCenter: CGPoint(x: 300, y: 250), endRadius: 420, options: [])
    sparkle(ctx, CGPoint(x: 225, y: 300), 38, 0.9)
    sparkle(ctx, CGPoint(x: 800, y: 245), 26, 0.75)
    sparkle(ctx, CGPoint(x: 810, y: 770), 32, 0.8)
    sparkle(ctx, CGPoint(x: 205, y: 760), 18, 0.6)
    ctx.restoreGState()

    // The page, tilted a little to the left.
    let w: CGFloat = 400, h: CGFloat = 460, fold: CGFloat = 92
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 595)
    ctx.rotate(by: -6 * .pi / 180)

    let page = CGMutablePath()
    let r: CGFloat = 36
    page.move(to: CGPoint(x: -w / 2 + r, y: -h / 2))
    page.addLine(to: CGPoint(x: w / 2 - fold, y: -h / 2))
    page.addLine(to: CGPoint(x: w / 2, y: -h / 2 + fold))
    page.addArc(tangent1End: CGPoint(x: w / 2, y: h / 2), tangent2End: CGPoint(x: -w / 2, y: h / 2), radius: r)
    page.addArc(tangent1End: CGPoint(x: -w / 2, y: h / 2), tangent2End: CGPoint(x: -w / 2, y: -h / 2), radius: r)
    page.addArc(tangent1End: CGPoint(x: -w / 2, y: -h / 2), tangent2End: CGPoint(x: w / 2, y: -h / 2), radius: r)
    page.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 22), blur: 36, color: rgb(0x8A2040, 0.35))
    ctx.addPath(page)
    ctx.setFillColor(rgb(0xFFFDF8))
    ctx.fillPath()
    ctx.restoreGState()

    // Folded corner.
    let dog = CGMutablePath()
    dog.move(to: CGPoint(x: w / 2 - fold, y: -h / 2))
    dog.addLine(to: CGPoint(x: w / 2 - fold, y: -h / 2 + fold - 22))
    dog.addQuadCurve(to: CGPoint(x: w / 2 - fold + 22, y: -h / 2 + fold),
                     control: CGPoint(x: w / 2 - fold, y: -h / 2 + fold))
    dog.addLine(to: CGPoint(x: w / 2, y: -h / 2 + fold))
    dog.closeSubpath()
    ctx.addPath(dog)
    ctx.setFillColor(rgb(0xF1E6F2))
    ctx.fillPath()

    // Face.
    for sx: CGFloat in [-1, 1] {
        ctx.setFillColor(navy)
        ctx.fillEllipse(in: CGRect(x: sx * 72 - 24, y: -78, width: 48, height: 62))
        ctx.setFillColor(rgb(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: sx * 72 - 10, y: -68, width: 18, height: 18))
        ctx.setFillColor(rgb(0xFF7FA0, 0.55))
        ctx.fillEllipse(in: CGRect(x: sx * 128 - 32, y: -4, width: 64, height: 40))
    }
    // Open, happy mouth with a little tongue.
    let mouth = CGMutablePath()
    mouth.move(to: CGPoint(x: -58, y: 4))
    mouth.addQuadCurve(to: CGPoint(x: 58, y: 4), control: CGPoint(x: 0, y: 14))
    mouth.addQuadCurve(to: CGPoint(x: -58, y: 4), control: CGPoint(x: 0, y: 104))
    mouth.closeSubpath()
    ctx.addPath(mouth)
    ctx.setFillColor(navy)
    ctx.fillPath()
    ctx.saveGState()
    ctx.addPath(mouth)
    ctx.clip()
    ctx.setFillColor(coral)
    ctx.fillEllipse(in: CGRect(x: -32, y: 36, width: 64, height: 50))
    ctx.restoreGState()

    // Markdown-ish text lines: a coral heading "#" bar and two body lines.
    func bar(_ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat, _ t: CGFloat, _ c: CGColor) {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x0, y: y - t / 2, width: x1 - x0, height: t),
                           cornerWidth: t / 2, cornerHeight: t / 2, transform: nil))
        ctx.setFillColor(c)
        ctx.fillPath()
    }
    // "#" glyph
    ctx.saveGState()
    ctx.setStrokeColor(coral)
    ctx.setLineWidth(11)
    ctx.setLineCap(.round)
    for dx: CGFloat in [-10, 12] {
        ctx.move(to: CGPoint(x: -134 + dx + 6, y: 110)); ctx.addLine(to: CGPoint(x: -134 + dx - 4, y: 160))
    }
    for dy: CGFloat in [125, 145] {
        ctx.move(to: CGPoint(x: -156, y: dy)); ctx.addLine(to: CGPoint(x: -104, y: dy))
    }
    ctx.strokePath()
    ctx.restoreGState()
    bar(-80, 60, 135, 28, coral)
    bar(-156, 156, 186, 18, rgb(0xE3DCF0))
    bar(-156, 96, 220, 18, rgb(0xE3DCF0))

    // A jaunty top hat perched on the page.
    ctx.saveGState()
    ctx.translateBy(x: -6, y: -h / 2 + 8)
    ctx.rotate(by: 13 * .pi / 180)
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 16, color: rgb(0x2D0A20, 0.35))
    let crown = CGMutablePath()
    crown.move(to: CGPoint(x: -88, y: -6))
    crown.addLine(to: CGPoint(x: -100, y: -168))
    crown.addQuadCurve(to: CGPoint(x: 100, y: -168), control: CGPoint(x: 0, y: -186))
    crown.addLine(to: CGPoint(x: 88, y: -6))
    crown.closeSubpath()
    ctx.addPath(crown)
    ctx.addPath(CGPath(roundedRect: CGRect(x: -150, y: -24, width: 300, height: 40),
                       cornerWidth: 20, cornerHeight: 20, transform: nil))
    ctx.setFillColor(navy)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.translateBy(x: -6, y: -h / 2 + 8)
    ctx.rotate(by: 13 * .pi / 180)
    // Hat band + shine.
    let band = CGMutablePath()
    band.move(to: CGPoint(x: -90, y: -24))
    band.addLine(to: CGPoint(x: -93, y: -64))
    band.addLine(to: CGPoint(x: 93, y: -64))
    band.addLine(to: CGPoint(x: 90, y: -24))
    band.closeSubpath()
    ctx.addPath(band)
    ctx.setFillColor(coral)
    ctx.fillPath()
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.22))
    ctx.setLineWidth(12)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: -68, y: -84)); ctx.addLine(to: CGPoint(x: -74, y: -150))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState()
}

func png(size: Int, to url: URL) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    drawIcon(ctx)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}

let support = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    png(size: base, to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    png(size: base * 2, to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
png(size: 1024, to: support.appendingPathComponent("AppIcon.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", support.appendingPathComponent("AppIcon.icns").path]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Support/AppIcon.icns and Support/AppIcon.png" : "iconutil failed")
