import CoreGraphics
import Foundation

/// A side of a rectangle.
public enum Side: String, Sendable, CaseIterable {
    case left, right, top, bottom

    /// Unit vector pointing out of the rectangle.
    public var normal: CGPoint {
        switch self {
        case .left: CGPoint(x: -1, y: 0)
        case .right: CGPoint(x: 1, y: 0)
        case .top: CGPoint(x: 0, y: -1)
        case .bottom: CGPoint(x: 0, y: 1)
        }
    }

    public var isHorizontal: Bool { self == .left || self == .right }

    public func midpoint(of rect: CGRect) -> CGPoint {
        switch self {
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        }
    }
}

/// A path element, independent of AppKit so routes can be tested and reused (canvas, minimap, hit testing).
public enum PathElement: Equatable, Sendable {
    case move(CGPoint)
    case line(CGPoint)
    case quad(CGPoint, control: CGPoint)
    case curve(CGPoint, control1: CGPoint, control2: CGPoint)

    public var endPoint: CGPoint {
        switch self {
        case let .move(p), let .line(p), let .quad(p, _), let .curve(p, _, _): p
        }
    }
}

/// The connector between a parent tab and a child tab.
public struct EdgeRoute: Equatable, Sendable {
    public var start: CGPoint
    public var end: CGPoint
    public var startSide: Side
    public var endSide: Side
    public var elements: [PathElement]

    /// Unit vector pointing into the child at the end of the edge (for arrowheads).
    public var endDirection: CGPoint { -endSide.normal }

    /// Bounding box of all points and control points (contains the drawn curve).
    public var bounds: CGRect {
        var points = [start]
        for element in elements {
            switch element {
            case let .move(p), let .line(p): points.append(p)
            case let .quad(p, c): points += [p, c]
            case let .curve(p, c1, c2): points += [p, c1, c2]
            }
        }
        return CGRect.boundingBox(of: points)
    }

    /// The route as a polyline with roughly `segments` points per curve.
    public func flattened(segments: Int = 16) -> [CGPoint] {
        var result: [CGPoint] = []
        var current = start
        for element in elements {
            switch element {
            case let .move(p):
                current = p
                result.append(p)
            case let .line(p):
                result.append(p)
                current = p
            case let .quad(p, c):
                for i in 1 ... segments {
                    let t = CGFloat(i) / CGFloat(segments)
                    let a = current.lerp(to: c, t), b = c.lerp(to: p, t)
                    result.append(a.lerp(to: b, t))
                }
                current = p
            case let .curve(p, c1, c2):
                let p0 = current
                for i in 1 ... segments {
                    let t = CGFloat(i) / CGFloat(segments)
                    let u = 1 - t
                    let x = u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x
                    let y = u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y
                    result.append(CGPoint(x: x, y: y))
                }
                current = p
            }
        }
        return result
    }

    /// Distance from `point` to the drawn edge.
    public func distance(to point: CGPoint) -> CGFloat {
        CanvasCore.distance(from: point, toPolyline: flattened())
    }

    /// The point halfway along the edge.
    public var midpoint: CGPoint {
        let points = flattened()
        guard points.count > 1 else { return start }
        var lengths: [CGFloat] = [0]
        for i in 1 ..< points.count { lengths.append(lengths[i - 1] + points[i].distance(to: points[i - 1])) }
        let half = lengths.last! / 2
        guard let i = lengths.firstIndex(where: { $0 >= half }), i > 0 else { return points[0] }
        let t = (half - lengths[i - 1]) / max(lengths[i] - lengths[i - 1], 0.0001)
        return points[i - 1].lerp(to: points[i], t)
    }
}

public enum EdgeRouter {
    /// Which sides to connect: the pair facing each other across the largest gap.
    public static func sides(from parent: CGRect, to child: CGRect) -> (start: Side, end: Side) {
        let right = child.minX - parent.maxX
        let left = parent.minX - child.maxX
        let down = child.minY - parent.maxY
        let up = parent.minY - child.maxY
        let horizontalGap = max(right, left)
        let verticalGap = max(down, up)
        if horizontalGap >= verticalGap {
            return right >= left ? (.right, .left) : (.left, .right)
        }
        return down >= up ? (.bottom, .top) : (.top, .bottom)
    }

    public static func route(from parent: CGRect, to child: CGRect, style: EdgeStyle,
                             cornerRadius: CGFloat = 24) -> EdgeRoute {
        let (startSide, endSide) = sides(from: parent, to: child)
        let start = startSide.midpoint(of: parent)
        let end = endSide.midpoint(of: child)
        var elements: [PathElement] = [.move(start)]

        switch style {
        case .straight:
            elements.append(.line(end))

        case .curved:
            let along = startSide.isHorizontal ? abs(end.x - start.x) : abs(end.y - start.y)
            let across = startSide.isHorizontal ? abs(end.y - start.y) : abs(end.x - start.x)
            let alongBend: CGFloat = along * 0.5
            let acrossBend: CGFloat = min(across * 0.25, 120)
            let bend: CGFloat = max(alongBend, acrossBend, 40)
            elements.append(.curve(end, control1: start + startSide.normal * bend, control2: end + endSide.normal * bend))

        case .elbow:
            if startSide.isHorizontal {
                let midX = (start.x + end.x) / 2
                let r = max(0, min(cornerRadius, abs(end.y - start.y) / 2, abs(midX - start.x)))
                if r < 0.5 || abs(end.y - start.y) < 1 {
                    elements += [.line(CGPoint(x: midX, y: start.y)), .line(CGPoint(x: midX, y: end.y)), .line(end)]
                } else {
                    let sx: CGFloat = midX >= start.x ? 1 : -1
                    let sy: CGFloat = end.y >= start.y ? 1 : -1
                    let ex: CGFloat = end.x >= midX ? 1 : -1
                    elements += [
                        .line(CGPoint(x: midX - sx * r, y: start.y)),
                        .quad(CGPoint(x: midX, y: start.y + sy * r), control: CGPoint(x: midX, y: start.y)),
                        .line(CGPoint(x: midX, y: end.y - sy * r)),
                        .quad(CGPoint(x: midX + ex * r, y: end.y), control: CGPoint(x: midX, y: end.y)),
                        .line(end),
                    ]
                }
            } else {
                let midY = (start.y + end.y) / 2
                let r = max(0, min(cornerRadius, abs(end.x - start.x) / 2, abs(midY - start.y)))
                if r < 0.5 || abs(end.x - start.x) < 1 {
                    elements += [.line(CGPoint(x: start.x, y: midY)), .line(CGPoint(x: end.x, y: midY)), .line(end)]
                } else {
                    let sy: CGFloat = midY >= start.y ? 1 : -1
                    let sx: CGFloat = end.x >= start.x ? 1 : -1
                    let ey: CGFloat = end.y >= midY ? 1 : -1
                    elements += [
                        .line(CGPoint(x: start.x, y: midY - sy * r)),
                        .quad(CGPoint(x: start.x + sx * r, y: midY), control: CGPoint(x: start.x, y: midY)),
                        .line(CGPoint(x: end.x - sx * r, y: midY)),
                        .quad(CGPoint(x: end.x, y: midY + ey * r), control: CGPoint(x: end.x, y: midY)),
                        .line(end),
                    ]
                }
            }
        }
        return EdgeRoute(start: start, end: end, startSide: startSide, endSide: endSide, elements: elements)
    }
}

/// Stable per-tree colors.
public enum TreeColoring {
    /// A palette slot derived from the root's id, so a tree keeps its color across launches.
    public static func paletteIndex(for root: UUID, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        withUnsafeBytes(of: root.uuid) { bytes in
            for byte in bytes {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01B3
            }
        }
        return Int(hash % UInt64(count))
    }

    /// Color string for every tab: the root's own color if set, otherwise a palette color.
    public static func colors(for index: TreeIndex, palette: [String]) -> [UUID: String] {
        var result: [UUID: String] = [:]
        guard !palette.isEmpty else { return result }
        for (id, root) in index.rootByID {
            result[id] = index.byID[root]?.color ?? palette[paletteIndex(for: root, count: palette.count)]
        }
        return result
    }
}
