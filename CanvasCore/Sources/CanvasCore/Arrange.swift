import CoreGraphics
import Foundation

public enum AlignmentEdge: String, CaseIterable, Sendable {
    case left, centerX, right, top, centerY, bottom
}

public enum Axis: Sendable { case horizontal, vertical }

/// Alignment and distribution of a set of items, expressed as translations to apply.
public enum Arrange {
    public static func align(_ rects: [UUID: CGRect], to edge: AlignmentEdge) -> [UUID: CGPoint] {
        guard rects.count > 1, let bounds = rects.values.unionRect else { return [:] }
        var deltas: [UUID: CGPoint] = [:]
        for (id, r) in rects {
            let delta: CGPoint
            switch edge {
            case .left: delta = CGPoint(x: bounds.minX - r.minX, y: 0)
            case .centerX: delta = CGPoint(x: bounds.midX - r.midX, y: 0)
            case .right: delta = CGPoint(x: bounds.maxX - r.maxX, y: 0)
            case .top: delta = CGPoint(x: 0, y: bounds.minY - r.minY)
            case .centerY: delta = CGPoint(x: 0, y: bounds.midY - r.midY)
            case .bottom: delta = CGPoint(x: 0, y: bounds.maxY - r.maxY)
            }
            if delta != .zero { deltas[id] = delta }
        }
        return deltas
    }

    /// Spreads items so the gaps between neighbours are equal, keeping the outermost items in place.
    public static func distribute(_ rects: [UUID: CGRect], axis: Axis) -> [UUID: CGPoint] {
        guard rects.count > 2 else { return [:] }
        let horizontal = axis == .horizontal
        let sorted = rects.sorted { horizontal ? $0.value.minX < $1.value.minX : $0.value.minY < $1.value.minY }
        let start = horizontal ? sorted.first!.value.minX : sorted.first!.value.minY
        let end = horizontal ? sorted.map(\.value.maxX).max()! : sorted.map(\.value.maxY).max()!
        let occupied = sorted.map { horizontal ? $0.value.width : $0.value.height }.reduce(0, +)
        let gap = (end - start - occupied) / CGFloat(sorted.count - 1)
        var cursor = start
        var deltas: [UUID: CGPoint] = [:]
        for (id, r) in sorted {
            let current = horizontal ? r.minX : r.minY
            let d = cursor - current
            if abs(d) > 0.01 { deltas[id] = horizontal ? CGPoint(x: d, y: 0) : CGPoint(x: 0, y: d) }
            cursor += (horizontal ? r.width : r.height) + gap
        }
        return deltas
    }
}

/// A smart guide shown while dragging: a vertical line at `position` (for `.vertical`)
/// or a horizontal one, spanning `start...end` along the other axis.
public struct Guide: Equatable, Sendable {
    public enum Orientation: Sendable { case vertical, horizontal }
    public var orientation: Orientation
    public var position: CGFloat
    public var start: CGFloat
    public var end: CGFloat
}

public struct SnapResult: Equatable, Sendable {
    public var offset: CGPoint
    public var guides: [Guide]
}

public enum Snapping {
    /// Snaps the edges and center of `moving` to those of `candidates` when they are within `threshold`.
    public static func snap(_ moving: CGRect, to candidates: [CGRect], threshold: CGFloat) -> SnapResult {
        func anchors(_ r: CGRect, _ axis: Axis) -> [CGFloat] {
            axis == .horizontal ? [r.minX, r.midX, r.maxX] : [r.minY, r.midY, r.maxY]
        }
        func best(_ axis: Axis) -> CGFloat? {
            var bestDelta: CGFloat?
            for candidate in candidates {
                for a in anchors(moving, axis) {
                    for b in anchors(candidate, axis) {
                        let d = b - a
                        if abs(d) <= threshold, abs(d) < abs(bestDelta ?? .infinity) { bestDelta = d }
                    }
                }
            }
            return bestDelta
        }
        let dx = best(.horizontal) ?? 0
        let dy = best(.vertical) ?? 0
        let snapped = moving.offsetBy(dx: dx, dy: dy)

        var guides: [Guide] = []
        for candidate in candidates {
            for a in anchors(snapped, .horizontal) where anchors(candidate, .horizontal).contains(where: { abs($0 - a) < 0.5 }) {
                guides.append(Guide(orientation: .vertical, position: a,
                                    start: min(snapped.minY, candidate.minY), end: max(snapped.maxY, candidate.maxY)))
            }
            for a in anchors(snapped, .vertical) where anchors(candidate, .vertical).contains(where: { abs($0 - a) < 0.5 }) {
                guides.append(Guide(orientation: .horizontal, position: a,
                                    start: min(snapped.minX, candidate.minX), end: max(snapped.maxX, candidate.maxX)))
            }
        }
        return SnapResult(offset: CGPoint(x: dx, y: dy), guides: guides)
    }

    public static func snapToGrid(_ value: CGFloat, grid: CGFloat) -> CGFloat {
        grid > 0 ? (value / grid).rounded() * grid : value
    }
}

// MARK: - Hit testing

public extension Annotation {
    /// Whether `point` (world coordinates) touches this annotation, with `tolerance` in world units.
    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .line, .arrow, .freehand:
            return distance(from: point, toPolyline: points) <= tolerance + style.strokeWidth * scale / 2
        case .text:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .rectangle, .ellipse, .diamond:
            let outline = Sketch.outline(kind: kind, rect: rect)
            if style.fillColor != nil || !text.isEmpty, outline.contains(point) { return true }
            let stroked = outline.copy(strokingWithWidth: tolerance * 2 + style.strokeWidth * scale,
                                       lineCap: .round, lineJoin: .round, miterLimit: 4)
            return stroked.contains(point)
        }
    }

    /// Whether the annotation intersects a selection rectangle (world coordinates).
    func intersects(_ selection: CGRect) -> Bool {
        if kind.isLinear {
            return points.contains { selection.contains($0) } || selection.contains(bounds)
        }
        return selection.intersects(rect)
    }
}
