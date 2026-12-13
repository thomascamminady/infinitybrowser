import CoreGraphics
import Foundation

/// Decides where new child tabs appear.
public struct SpawnPlanner: Sendable {
    public var spawn: AppConfig.Spawn
    public var layout: AppConfig.Layout

    public init(spawn: AppConfig.Spawn, layout: AppConfig.Layout) {
        self.spawn = spawn
        self.layout = layout
    }

    /// Size of a new child: the parent's size or the configured default.
    public func childSize(parent: CGRect?, defaultSize: CGSize) -> CGSize {
        switch spawn.childSize {
        case .parent: parent?.size ?? defaultSize
        case .default: defaultSize
        }
    }

    /// A free frame for a new child of `parentID`, following the layout direction.
    ///
    /// `nextToSiblings` stacks the child after its existing siblings (where Tidy Up would put it);
    /// `nearParent` takes the free spot beside the parent that is closest to it.
    public func frame(forChildOf parentID: UUID, size: CGSize, in document: CanvasDocument) -> CGRect {
        let index = TreeIndex(document)
        guard let parent = index.byID[parentID] else { return CGRect(origin: .zero, size: size) }
        let direction = layout.mode == .radial ? .right : layout.direction
        let axes = LayoutAxes(direction)
        let visible = index.visibleIDs
        let obstacles = document.nodes.filter { $0.id != parentID && visible.contains($0.id) }.map(\.frame)
            + [parent.frame]
        let gap = layout.siblingGap
        let crossDirection: LayoutDirection = axes.vertical ? .right : .down

        // The edge of the column next to the parent, facing it.
        let parentFar = axes.sign > 0 ? axes.mainEnd(parent.frame) : axes.mainStart(parent.frame)
        let columnEdge = parentFar + axes.sign * layout.levelGap
        func frameAt(edge: CGFloat, crossStart: CGFloat) -> CGRect {
            let mainStart = axes.sign > 0 ? edge : edge - axes.main(size)
            return axes.rect(mainStart: mainStart, crossStart: crossStart, size: size)
        }

        // Siblings on the growing side of the parent.
        let parentMid = axes.mainMid(parent.frame)
        let siblings = (index.childIDs[parentID] ?? []).compactMap { index.byID[$0] }
            .filter { visible.contains($0.id) && axes.sign * (axes.mainMid($0.frame) - parentMid) > 0 }

        switch spawn.placement {
        case .nextToSiblings:
            if let last = siblings.max(by: { axes.crossEnd($0.frame) < axes.crossEnd($1.frame) }) {
                let edge = axes.sign > 0 ? siblings.map { axes.mainStart($0.frame) }.min()!
                    : siblings.map { axes.mainEnd($0.frame) }.max()!
                let preferred = frameAt(edge: edge, crossStart: axes.crossEnd(last.frame) + gap)
                return Placement.freeFrame(near: preferred, obstacles: obstacles, spacing: gap, direction: crossDirection)
            }
            let preferred = frameAt(edge: columnEdge, crossStart: axes.crossStart(parent.frame))
            return Placement.freeFrame(near: preferred, obstacles: obstacles, spacing: gap, direction: crossDirection)

        case .nearParent:
            let preferred = frameAt(edge: columnEdge, crossStart: axes.crossStart(parent.frame))
            return Placement.nearestFreeFrame(near: preferred, obstacles: obstacles, spacing: gap, vertical: !axes.vertical)
        }
    }

    /// Where a child appears from when it animates in: a small rect at the parent's exit point.
    public func origin(forChildFrame child: CGRect, parent: CGRect) -> CGRect {
        let (side, _) = EdgeRouter.sides(from: parent, to: child, preferring: layout.direction.edgeAxis)
        let point = side.midpoint(of: parent)
        let s = CGSize(width: child.width * 0.15, height: child.height * 0.15)
        return CGRect(x: point.x - s.width / 2, y: point.y - s.height / 2, width: s.width, height: s.height)
    }
}

/// Maps the whole canvas into the minimap and back.
public struct MinimapProjection: Equatable, Sendable {
    /// The world rect shown in the minimap (content plus viewport, letterboxed to the minimap's aspect).
    public var world: CGRect
    public var scale: CGFloat
    public var size: CGSize

    /// - Parameters:
    ///   - content: bounds of everything on the canvas (may be null).
    ///   - viewport: the visible world rect (always shown).
    public init(content: CGRect, viewport: CGRect, size: CGSize, padding: CGFloat = 8) {
        self.size = size
        var world = content.isNull || content.isEmpty ? viewport : content.union(viewport)
        if world.width <= 0 || world.height <= 0 { world = CGRect(x: world.minX, y: world.minY, width: 1, height: 1) }
        let available = CGSize(width: max(size.width - 2 * padding, 1), height: max(size.height - 2 * padding, 1))
        let scale = min(available.width / world.width, available.height / world.height)
        // Letterbox: center the world in the minimap.
        let shownWidth = size.width / scale
        let shownHeight = size.height / scale
        self.world = CGRect(x: world.midX - shownWidth / 2, y: world.midY - shownHeight / 2, width: shownWidth, height: shownHeight)
        self.scale = scale
    }

    public func toMinimap(_ point: CGPoint) -> CGPoint { (point - world.origin) * scale }
    public func toMinimap(_ rect: CGRect) -> CGRect {
        CGRect(origin: toMinimap(rect.origin), size: rect.size * scale)
    }

    public func toWorld(_ point: CGPoint) -> CGPoint { point / scale + world.origin }

    /// Camera that puts world point under minimap `point` at the center of the view.
    public func camera(centeredAt point: CGPoint, zoom: CGFloat, viewSize: CGSize) -> Camera {
        let center = toWorld(point)
        return Camera(origin: CGPoint(x: center.x - viewSize.width / 2 / zoom, y: center.y - viewSize.height / 2 / zoom), zoom: zoom)
    }
}
