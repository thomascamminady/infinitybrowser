import CoreGraphics
import Foundation

// MARK: - Vector helpers

public extension CGPoint {
    static func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint { CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y) }
    static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint { CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
    static func * (lhs: CGPoint, rhs: CGFloat) -> CGPoint { CGPoint(x: lhs.x * rhs, y: lhs.y * rhs) }
    static func / (lhs: CGPoint, rhs: CGFloat) -> CGPoint { CGPoint(x: lhs.x / rhs, y: lhs.y / rhs) }
    static prefix func - (point: CGPoint) -> CGPoint { CGPoint(x: -point.x, y: -point.y) }
    static func += (lhs: inout CGPoint, rhs: CGPoint) { lhs = lhs + rhs }
    static func -= (lhs: inout CGPoint, rhs: CGPoint) { lhs = lhs - rhs }

    var length: CGFloat { hypot(x, y) }

    func distance(to other: CGPoint) -> CGFloat { (self - other).length }

    func lerp(to other: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: x + (other.x - x) * t, y: y + (other.y - y) * t)
    }

    var normalized: CGPoint {
        let len = length
        return len > 0 ? self / len : .zero
    }

    /// Perpendicular vector (rotated 90° counter-clockwise in a y-down system).
    var perpendicular: CGPoint { CGPoint(x: -y, y: x) }
}

public extension CGSize {
    static func * (lhs: CGSize, rhs: CGFloat) -> CGSize { CGSize(width: lhs.width * rhs, height: lhs.height * rhs) }
    static func / (lhs: CGSize, rhs: CGFloat) -> CGSize { CGSize(width: lhs.width / rhs, height: lhs.height / rhs) }
}

public extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    /// The normalized rectangle spanned by two arbitrary corner points.
    init(corner a: CGPoint, _ b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    static func boundingBox(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Maps a point expressed relative to `self` into `target`, preserving its relative position.
    func map(_ point: CGPoint, to target: CGRect) -> CGPoint {
        let u = width == 0 ? 0 : (point.x - minX) / width
        let v = height == 0 ? 0 : (point.y - minY) / height
        return CGPoint(x: target.minX + u * target.width, y: target.minY + v * target.height)
    }

    func translated(by delta: CGPoint) -> CGRect { offsetBy(dx: delta.x, dy: delta.y) }
}

public extension Sequence where Element == CGRect {
    /// Union of all rectangles, or `nil` when the sequence is empty.
    var unionRect: CGRect? {
        var result: CGRect?
        for rect in self { result = result.map { $0.union(rect) } ?? rect }
        return result
    }
}

// MARK: - Distances

public func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
    let ab = b - a
    let lengthSquared = ab.x * ab.x + ab.y * ab.y
    guard lengthSquared > 0 else { return p.distance(to: a) }
    let t = max(0, min(1, ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / lengthSquared))
    return p.distance(to: a + ab * t)
}

public func distance(from p: CGPoint, toPolyline points: [CGPoint]) -> CGFloat {
    guard let first = points.first else { return .infinity }
    guard points.count > 1 else { return p.distance(to: first) }
    var best = CGFloat.infinity
    for i in 0 ..< points.count - 1 {
        best = min(best, distance(from: p, toSegment: points[i], points[i + 1]))
    }
    return best
}

/// Ramer–Douglas–Peucker polyline simplification.
public func simplify(_ points: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
    guard points.count > 2 else { return points }
    var maxDistance: CGFloat = 0
    var index = 0
    let first = points[0], last = points[points.count - 1]
    for i in 1 ..< points.count - 1 {
        let d = distance(from: points[i], toSegment: first, last)
        if d > maxDistance { maxDistance = d; index = i }
    }
    guard maxDistance > epsilon else { return [first, last] }
    let left = simplify(Array(points[0 ... index]), epsilon: epsilon)
    let right = simplify(Array(points[index...]), epsilon: epsilon)
    return Array(left.dropLast()) + right
}

/// Constrains `point` so the segment from `origin` snaps to multiples of `step` radians.
public func snapAngle(_ point: CGPoint, around origin: CGPoint, step: CGFloat = .pi / 12) -> CGPoint {
    let d = point - origin
    let angle = (atan2(d.y, d.x) / step).rounded() * step
    let len = d.length
    return origin + CGPoint(x: cos(angle) * len, y: sin(angle) * len)
}

public func clamp<T: Comparable>(_ value: T, _ lower: T, _ upper: T) -> T {
    min(max(value, lower), upper)
}
