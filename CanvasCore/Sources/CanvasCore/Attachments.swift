import CoreGraphics
import Foundation

// MARK: - Drawings that belong to tabs
//
// A drawing made on or beside a tab belongs to that tab. It moves when the tab moves (by hand,
// Tidy Up, or a new tab pushing it aside). It goes along when the tab moves to another canvas,
// hides while the tab is folded away, and closes and reopens with it. An arrow from one tab to
// another belongs to both and stretches between them.
//
// Which tab a drawing belongs to is decided when it is drawn, moved or resized, never when a tab
// moves past it, so drawings don't jump from tab to tab on their own.

public extension Annotation {
    /// The tabs this drawing belongs to: its tab, and for an arrow between two tabs the one at its end.
    var tabIDs: [UUID] { [tabID, endTabID].compactMap(\.self) }

    /// How far a point beside or on a tab moves when the tab goes from `old` to `new`. It keeps its
    /// distance to the tab's nearest edges, so a note to the right of a tab stays beside it when
    /// the tab gets wider.
    static func followingOffset(_ point: CGPoint, from old: CGRect, to new: CGRect) -> CGPoint {
        CGPoint(x: point.x <= old.midX ? new.minX - old.minX : new.maxX - old.maxX,
                y: point.y <= old.midY ? new.minY - old.minY : new.maxY - old.maxY)
    }

    /// This drawing after its tabs moved. `start` is how its tab moved (for an arrow between two
    /// tabs, the tab at its start) and `end` how the tab at the arrow's end moved; pass a tab that
    /// stayed as `(frame, frame)`.
    func following(start: (from: CGRect, to: CGRect)?, end: (from: CGRect, to: CGRect)? = nil) -> Annotation {
        var moved = self
        if kind != .freehand, endTabID != nil, points.count == 2, let start, let end {
            moved.points = Self.straightArrow(points[0], points[1], start: start, end: end)
            return moved
        }
        if kind.isLinear, endTabID != nil, points.count >= 2 {
            let a = start.map { Self.followingOffset(points[0], from: $0.from, to: $0.to) } ?? .zero
            let b = end.map { Self.followingOffset(points[points.count - 1], from: $0.from, to: $0.to) } ?? .zero
            // Each end moves with its tab; the points between move in proportion to how far along they are.
            var along: [CGFloat] = [0]
            for i in 1 ..< points.count { along.append(along[i - 1] + points[i].distance(to: points[i - 1])) }
            let total = along[along.count - 1]
            moved.points = points.indices.map { i in
                let t = total > 0 ? along[i] / total : CGFloat(i) / CGFloat(points.count - 1)
                return points[i] + a.lerp(to: b, t)
            }
            return moved
        }
        guard let start else { return self }
        moved.translate(by: Self.followingOffset(bounds.center, from: start.from, to: start.to))
        return moved
    }

    /// A straight arrow between two tabs after they moved. It aims at the same spots on the tabs.
    /// An end that was outside its tab stays just outside it, where the line between the tabs
    /// crosses the tab's edge, so the arrow never cuts across a tab. An end inside a page stays on
    /// that spot of the page.
    private static func straightArrow(_ p: CGPoint, _ q: CGPoint, start: (from: CGRect, to: CGRect),
                                      end: (from: CGRect, to: CGRect)) -> [CGPoint] {
        func aim(_ point: CGPoint, _ tab: (from: CGRect, to: CGRect)) -> (spot: CGPoint, gap: CGFloat?) {
            let r = tab.from
            let fx = r.width > 0 ? clamp((point.x - r.minX) / r.width, 0, 1) : 0.5
            let fy = r.height > 0 ? clamp((point.y - r.minY) / r.height, 0, 1) : 0.5
            let spot = CGPoint(x: tab.to.minX + fx * tab.to.width, y: tab.to.minY + fy * tab.to.height)
            let inside = point.x > r.minX && point.x < r.maxX && point.y > r.minY && point.y < r.maxY
            return (spot, inside ? nil : point.distance(to: CGPoint(x: r.minX + fx * r.width, y: r.minY + fy * r.height)))
        }
        /// Where the way from `from` (in `rect`) toward `to` leaves `rect`.
        func exit(_ from: CGPoint, toward to: CGPoint, _ rect: CGRect) -> CGPoint {
            let d = to - from
            var t: CGFloat = 1
            if d.x > 0 { t = min(t, (rect.maxX - from.x) / d.x) } else if d.x < 0 { t = min(t, (rect.minX - from.x) / d.x) }
            if d.y > 0 { t = min(t, (rect.maxY - from.y) / d.y) } else if d.y < 0 { t = min(t, (rect.minY - from.y) / d.y) }
            return from + d * max(0, t)
        }
        let a = aim(p, start), b = aim(q, end)
        let first = a.gap.map { exit(a.spot, toward: b.spot, start.to.insetBy(dx: -$0, dy: -$0)) } ?? a.spot
        let last = b.gap.map { exit(b.spot, toward: a.spot, end.to.insetBy(dx: -$0, dy: -$0)) } ?? b.spot
        return [first, last]
    }

    /// Drops links to tabs that are gone. An arrow left with one tab belongs to that one.
    mutating func keepAttachments(to existing: Set<UUID>) {
        if let id = tabID, !existing.contains(id) { tabID = nil }
        if let id = endTabID, !existing.contains(id) { endTabID = nil }
        if tabID == nil { swap(&tabID, &endTabID) }
        if endTabID == tabID || kind == .freehand || !kind.isLinear { endTabID = nil }
    }
}

public extension CanvasDocument {
    /// How close (in canvas points) a drawing must be to a tab to belong to it.
    static let attachDistance: CGFloat = 160

    /// The tabs a drawing belongs to, judged from where it is now. A drawing never attaches to a
    /// tab that is folded away (`visible`; all tabs when nil).
    /// - A line or arrow with an end on a tab belongs to that tab. One from a tab to another tab
    ///   belongs to both.
    /// - A drawing around exactly one tab belongs to it. One around several tabs marks a region
    ///   and belongs to none: group the tabs to keep it with them.
    /// - Otherwise it belongs to the tab it is on, or the nearest one within `distance`.
    func tabsForDrawing(_ annotation: Annotation, visible: Set<UUID>? = nil,
                        distance: CGFloat = CanvasDocument.attachDistance) -> (tab: UUID?, endTab: UUID?) {
        // Front-most first, so a drawing over overlapping tabs goes with the one on top.
        let tabs = nodes.reversed().filter { visible?.contains($0.id) ?? true }
        guard !tabs.isEmpty else { return (nil, nil) }

        if annotation.kind == .line || annotation.kind == .arrow, let first = annotation.points.first, let last = annotation.points.last {
            let reach = max(24, distance / 4)
            func tab(at point: CGPoint) -> UUID? { tabs.first { $0.frame.insetBy(dx: -reach, dy: -reach).contains(point) }?.id }
            let start = tab(at: first), end = tab(at: last)
            if let start, let end, start != end { return (start, end) }
            if let either = start ?? end { return (either, nil) }
        }

        let bounds = annotation.bounds
        let enclosed = tabs.filter { bounds.contains($0.frame) }
        if enclosed.count > 1 { return (nil, nil) }
        if let only = enclosed.first { return (only.id, nil) }

        func gap(_ frame: CGRect) -> CGFloat {
            let dx = max(frame.minX - bounds.maxX, bounds.minX - frame.maxX, 0)
            let dy = max(frame.minY - bounds.maxY, bounds.minY - frame.maxY, 0)
            return (dx * dx + dy * dy).squareRoot()
        }
        func centerDistance(_ frame: CGRect) -> CGFloat {
            let c = bounds.center
            return CGPoint(x: clamp(c.x, frame.minX, frame.maxX), y: clamp(c.y, frame.minY, frame.maxY)).distance(to: c)
        }
        var best: (id: UUID, gap: CGFloat, center: CGFloat)?
        for tab in tabs {
            let g = gap(tab.frame)
            guard g <= distance else { continue }
            let c = centerDistance(tab.frame)
            if best == nil || g < best!.gap - 0.5 || (abs(g - best!.gap) <= 0.5 && c < best!.center) { best = (tab.id, g, c) }
        }
        return (best?.id, nil)
    }

    /// Attaches the drawings `ids` to the tabs they are on or beside now, after being drawn, moved
    /// or resized. Drawings set to stay on the canvas are left alone.
    mutating func attachDrawings(_ ids: Set<UUID>, distance: CGFloat = CanvasDocument.attachDistance) {
        guard !ids.isEmpty, annotations.contains(where: { ids.contains($0.id) }) else { return }
        let visible = TreeIndex(self).visibleIDs
        for i in annotations.indices where ids.contains(annotations[i].id) {
            if annotations[i].staysOnCanvas {
                annotations[i].tabID = nil
                annotations[i].endTabID = nil
                continue
            }
            let (tab, end) = tabsForDrawing(annotations[i], visible: visible, distance: distance)
            annotations[i].tabID = tab
            annotations[i].endTabID = end
        }
    }

    /// After a change from `before`, drawings whose tabs moved move with them, unless the change
    /// moved the drawing itself (it was dragged along with its tab, say).
    mutating func followTabs(from before: CanvasDocument) {
        guard annotations.contains(where: { $0.tabID != nil }) else { return }
        let oldFrames = Dictionary(before.nodes.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        let newFrames = Dictionary(nodes.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        let oldDrawings = Dictionary(before.annotations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func frames(_ id: UUID?) -> (from: CGRect, to: CGRect)? {
            guard let id, let from = oldFrames[id], let to = newFrames[id] else { return nil }
            return (from, to)
        }
        for i in annotations.indices {
            let drawing = annotations[i]
            guard let tab = drawing.tabID, let old = oldDrawings[drawing.id],
                  old.rect == drawing.rect, old.points == drawing.points else { continue }
            let start = frames(tab), end = frames(drawing.endTabID)
            guard start.map({ $0.from != $0.to }) == true || end.map({ $0.from != $0.to }) == true else { continue }
            annotations[i] = drawing.following(start: start, end: end)
        }
    }

    /// The drawings that belong to any of `tabs`.
    func drawings(on tabs: Set<UUID>) -> [Annotation] {
        annotations.filter { $0.tabIDs.contains(where: tabs.contains) }
    }
}
