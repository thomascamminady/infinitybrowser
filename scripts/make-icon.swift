#!/usr/bin/env swift
// Renders the app icon: a tree of three browser "tabs" on a dotted canvas.
// Usage: swift scripts/make-icon.swift InfinityBrowser/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let unit = s / 1024

    // Squircle background with a soft indigo → teal gradient.
    let inset = 100 * unit
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = CGPath(roundedRect: body, cornerWidth: 185 * unit, cornerHeight: 185 * unit, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 30 * unit, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 0.98, green: 0.98, blue: 1.0, alpha: 1).cgColor,
        NSColor(srgbRed: 0.90, green: 0.92, blue: 0.99, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])

    // Dotted canvas.
    ctx.setFillColor(NSColor(srgbRed: 0.35, green: 0.38, blue: 0.6, alpha: 0.18).cgColor)
    var y = body.minY + 40 * unit
    while y < body.maxY {
        var x = body.minX + 40 * unit
        while x < body.maxX {
            ctx.fillEllipse(in: CGRect(x: x - 5 * unit, y: y - 5 * unit, width: 10 * unit, height: 10 * unit))
            x += 62 * unit
        }
        y += 62 * unit
    }

    // Tabs (y-up coordinates).
    let root = CGRect(x: 205 * unit, y: 420 * unit, width: 300 * unit, height: 220 * unit)
    let childA = CGRect(x: 600 * unit, y: 600 * unit, width: 230 * unit, height: 170 * unit)
    let childB = CGRect(x: 600 * unit, y: 250 * unit, width: 230 * unit, height: 170 * unit)

    // Edges.
    ctx.setStrokeColor(NSColor(srgbRed: 0.27, green: 0.3, blue: 0.55, alpha: 0.55).cgColor)
    ctx.setLineWidth(16 * unit)
    ctx.setLineCap(.round)
    for child in [childA, childB] {
        let start = CGPoint(x: root.maxX, y: root.midY)
        let end = CGPoint(x: child.minX, y: child.midY)
        ctx.move(to: start)
        ctx.addCurve(to: end, control1: CGPoint(x: start.x + 70 * unit, y: start.y), control2: CGPoint(x: end.x - 70 * unit, y: end.y))
        ctx.strokePath()
    }

    func tab(_ rect: CGRect, accent: NSColor) {
        let radius = 30 * unit
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8 * unit), blur: 24 * unit, color: NSColor.black.withAlphaComponent(0.22).cgColor)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        let header = CGRect(x: rect.minX, y: rect.maxY - rect.height * 0.26, width: rect.width, height: rect.height * 0.26)
        ctx.setFillColor(accent.cgColor)
        ctx.fill(header)
        ctx.setFillColor(NSColor(white: 0.82, alpha: 1).cgColor)
        for i in 0 ..< 3 {
            let lineY = rect.minY + rect.height * (0.18 + CGFloat(i) * 0.17)
            let width = rect.width * (i == 2 ? 0.45 : 0.72)
            ctx.addPath(CGPath(roundedRect: CGRect(x: rect.minX + rect.width * 0.12, y: lineY, width: width, height: rect.height * 0.07),
                               cornerWidth: 6 * unit, cornerHeight: 6 * unit, transform: nil))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }
    tab(root, accent: NSColor(srgbRed: 0.33, green: 0.36, blue: 0.95, alpha: 1))
    tab(childA, accent: NSColor(srgbRed: 0.12, green: 0.72, blue: 0.68, alpha: 1))
    tab(childB, accent: NSColor(srgbRed: 0.96, green: 0.55, blue: 0.2, alpha: 1))

    // A hand-drawn circle around the root, Excalidraw style.
    ctx.setStrokeColor(NSColor(srgbRed: 0.88, green: 0.19, blue: 0.19, alpha: 0.9).cgColor)
    ctx.setLineWidth(12 * unit)
    ctx.addEllipse(in: root.insetBy(dx: -50 * unit, dy: -60 * unit).offsetBy(dx: 6 * unit, dy: -4 * unit))
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! render(size: pixels).write(to: output.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: output.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icon images to \(output.path)")
