#!/usr/bin/env swift
// Renders the app icon: a white infinity sign on an indigo squircle with a faint dotted canvas.
// Usage: swift scripts/make-icon.swift <AppIcon.appiconset> [preview.png]
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
let output = URL(fileURLWithPath: arguments.first ?? ".")
let preview = arguments.count > 1 ? URL(fileURLWithPath: arguments[1]) : nil

/// The lemniscate of Bernoulli, centered on `center`, `width` wide.
func infinityPath(center: CGPoint, width: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let a = width / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let d = 1 + sin(t) * sin(t)
        let point = CGPoint(x: center.x + a * cos(t) / d, y: center.y + a * sin(t) * cos(t) / d * 1.15)
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let unit = s / 1024

    // Squircle (macOS icon grid: 824 pt body in a 1024 canvas) with a drop shadow.
    let inset = 100 * unit
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = CGPath(roundedRect: body, cornerWidth: 185 * unit, cornerHeight: 185 * unit, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 30 * unit, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 0.42, green: 0.40, blue: 0.93, alpha: 1).cgColor, // indigo
        NSColor(srgbRed: 0.27, green: 0.22, blue: 0.72, alpha: 1).cgColor, // deep violet
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])

    // The infinite canvas: a faint dot grid (left out at tiny sizes, where it would be noise).
    if size >= 64 {
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.13).cgColor)
        let step = 64 * unit, dot = 9 * unit
        var y = body.minY + step / 2
        while y < body.maxY {
            var x = body.minX + step / 2
            while x < body.maxX {
                ctx.fillEllipse(in: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot))
                x += step
            }
            y += step
        }
    }

    // ∞, thick and white, with a soft shadow; thicker at small sizes so it stays legible.
    let center = CGPoint(x: s / 2, y: s / 2)
    let path = infinityPath(center: center, width: 640 * unit)
    let lineWidth = max(92 * unit, size <= 32 ? 2.6 : 0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8 * unit), blur: 22 * unit, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(path)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(lineWidth)
    ctx.strokePath()
    ctx.restoreGState()

    // Two "tabs" where the loops are widest: the nodes of the tree.
    if size >= 64 {
        for x in [center.x - 214 * unit, center.x + 214 * unit] {
            let r = 34 * unit
            ctx.setFillColor(NSColor(srgbRed: 0.27, green: 0.22, blue: 0.72, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: x - r, y: center.y - r, width: 2 * r, height: 2 * r))
            ctx.setFillColor(NSColor.white.cgColor)
            let inner = 18 * unit
            ctx.fillEllipse(in: CGRect(x: x - inner, y: center.y - inner, width: 2 * inner, height: 2 * inner))
        }
    }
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
if let preview { try! render(size: 512).write(to: preview) }
print("Wrote \(images.count) icon images to \(output.path)" + (preview.map { " and \($0.path)" } ?? ""))
