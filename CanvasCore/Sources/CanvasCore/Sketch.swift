import CoreGraphics
import Foundation

/// A small deterministic random number generator (SplitMix64), so hand-drawn jitter is stable per shape.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    public mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform value in -1...1.
    public mutating func signedUnit() -> CGFloat {
        CGFloat(Double(next() >> 11) / Double(1 << 53)) * 2 - 1
    }
}

/// Generates "hand-drawn" paths in the spirit of rough.js / Excalidraw.
/// With `roughness == 0` every function produces the exact geometric shape.
public enum Sketch {
    /// Adds a sketchy line from `a` to `b`. Rough lines are drawn twice with independent jitter.
    public static func addLine(
        _ path: CGMutablePath, from a: CGPoint, to b: CGPoint, roughness: CGFloat, rng: inout SeededRandom
    ) {
        guard roughness > 0 else {
            path.move(to: a)
            path.addLine(to: b)
            return
        }
        let length = a.distance(to: b)
        let offset = min(length * 0.08, 2.2) * roughness
        let direction = (b - a).normalized
        let normal = direction.perpendicular
        for pass in 0 ..< 2 {
            let scale: CGFloat = pass == 0 ? 1 : 0.6
            func jitter() -> CGPoint {
                CGPoint(x: rng.signedUnit() * offset * scale, y: rng.signedUnit() * offset * scale)
            }
            let start = a + jitter()
            let end = b + jitter()
            let bow = normal * (length * 0.012 * roughness * rng.signedUnit())
            let control = a.lerp(to: b, 0.5 + 0.1 * rng.signedUnit()) + bow + jitter()
            path.move(to: start)
            path.addQuadCurve(to: end, control: control)
        }
    }

    public static func polyline(_ points: [CGPoint], closed: Bool, roughness: CGFloat, seed: UInt64) -> CGPath {
        let path = CGMutablePath()
        guard points.count > 1 else { return path }
        var rng = SeededRandom(seed: seed)
        if roughness == 0 {
            path.addLines(between: points)
            if closed { path.closeSubpath() }
            return path
        }
        let segments = closed ? points.count : points.count - 1
        for i in 0 ..< segments {
            addLine(path, from: points[i], to: points[(i + 1) % points.count], roughness: roughness, rng: &rng)
        }
        return path
    }

    public static func rectangle(_ rect: CGRect, roughness: CGFloat, seed: UInt64) -> CGPath {
        if roughness == 0 {
            let radius = min(rect.width, rect.height) * 0.08
            return CGPath(roundedRect: rect, cornerWidth: min(radius, 16), cornerHeight: min(radius, 16), transform: nil)
        }
        return polyline(corners(of: rect), closed: true, roughness: roughness, seed: seed)
    }

    public static func diamond(_ rect: CGRect, roughness: CGFloat, seed: UInt64) -> CGPath {
        polyline(diamondPoints(in: rect), closed: true, roughness: roughness, seed: seed)
    }

    public static func ellipse(_ rect: CGRect, roughness: CGFloat, seed: UInt64) -> CGPath {
        guard roughness > 0 else { return CGPath(ellipseIn: rect, transform: nil) }
        var rng = SeededRandom(seed: seed)
        let path = CGMutablePath()
        let count = 18
        for pass in 0 ..< 2 {
            let phase = rng.signedUnit() * 0.3
            var points: [CGPoint] = []
            // Overshoot slightly past a full turn like a quick pen stroke.
            let overshoot = pass == 0 ? 1 : 2
            for i in 0 ..< count + overshoot {
                let angle = phase + CGFloat(i) / CGFloat(count) * 2 * .pi
                let wobble = 1 + 0.025 * roughness * rng.signedUnit() * CGFloat(pass + 1)
                points.append(CGPoint(
                    x: rect.midX + cos(angle) * rect.width / 2 * wobble,
                    y: rect.midY + sin(angle) * rect.height / 2 * wobble
                ))
            }
            path.addPath(smoothPath(points))
        }
        return path
    }

    /// Outline used for filling and hit-testing (no jitter).
    public static func outline(kind: AnnotationKind, rect: CGRect) -> CGPath {
        switch kind {
        case .ellipse: return CGPath(ellipseIn: rect, transform: nil)
        case .diamond:
            let path = CGMutablePath()
            path.addLines(between: diamondPoints(in: rect))
            path.closeSubpath()
            return path
        default: return CGPath(rect: rect, transform: nil)
        }
    }

    /// Parallel hatch lines covering `rect`; callers clip them to the shape outline.
    public static func hachure(
        in rect: CGRect, gap: CGFloat, angle: CGFloat = -41 * .pi / 180,
        roughness: CGFloat, seed: UInt64, cross: Bool = false
    ) -> CGPath {
        let path = CGMutablePath()
        guard gap > 0, rect.width > 0, rect.height > 0 else { return path }
        var rng = SeededRandom(seed: seed ^ 0xA5A5_A5A5)
        let radius = hypot(rect.width, rect.height) / 2
        let center = rect.center
        let angles = cross ? [angle, angle + .pi / 2] : [angle]
        for theta in angles {
            let direction = CGPoint(x: cos(theta), y: sin(theta))
            let normal = direction.perpendicular
            var d = -radius + gap / 2
            while d < radius {
                let mid = center + normal * d
                addLine(path, from: mid - direction * radius, to: mid + direction * radius,
                        roughness: roughness * 0.5, rng: &rng)
                d += gap
            }
        }
        return path
    }

    /// A Catmull-Rom spline through `points`, converted to cubic Béziers.
    public static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            if points.count == 2 { path.addLine(to: points[1]) }
            return path
        }
        for i in 0 ..< points.count - 1 {
            let p0 = points[max(i - 1, 0)]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = points[min(i + 2, points.count - 1)]
            let c1 = p1 + (p2 - p0) / 6
            let c2 = p2 - (p3 - p1) / 6
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    /// The two outer points of an arrowhead whose tip is `tip`, pointing away from `from`.
    public static func arrowHead(tip: CGPoint, from: CGPoint, size: CGFloat) -> (CGPoint, CGPoint) {
        let back = (from - tip).normalized
        let spread: CGFloat = .pi / 7
        func rotate(_ v: CGPoint, _ a: CGFloat) -> CGPoint {
            CGPoint(x: v.x * cos(a) - v.y * sin(a), y: v.x * sin(a) + v.y * cos(a))
        }
        return (tip + rotate(back, spread) * size, tip + rotate(back, -spread) * size)
    }

    static func corners(of rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    static func diamondPoints(in rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
         CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)]
    }
}
