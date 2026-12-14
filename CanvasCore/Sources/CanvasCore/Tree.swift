import CoreGraphics
import Foundation

// MARK: - Index

/// A read-only index over the tab forest. Building it is O(n); every query is then O(answer).
/// Build one per operation instead of calling the O(n) document helpers in a loop.
public struct TreeIndex: Sendable {
    public let byID: [UUID: BrowserNode]
    /// Children per parent, in document order (unsorted).
    public let childIDs: [UUID: [UUID]]
    /// Tabs without a (surviving) parent, in document order.
    public let rootIDs: [UUID]

    public init(_ nodes: [BrowserNode]) {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var childIDs: [UUID: [UUID]] = [:]
        var rootIDs: [UUID] = []
        var seen = Set<UUID>()
        for node in nodes where seen.insert(node.id).inserted {
            if let parent = node.parentID, parent != node.id, byID[parent] != nil {
                childIDs[parent, default: []].append(node.id)
            } else {
                rootIDs.append(node.id)
            }
        }
        self.byID = byID
        self.childIDs = childIDs
        self.rootIDs = rootIDs
    }

    public init(_ document: CanvasDocument) { self.init(document.nodes) }

    public func node(_ id: UUID) -> BrowserNode? { byID[id] }

    /// Valid parent of `id`, or nil for roots (dangling parent references count as roots).
    public func parent(of id: UUID) -> UUID? {
        guard let parent = byID[id]?.parentID, parent != id, byID[parent] != nil else { return nil }
        return parent
    }

    /// Children ordered top-to-bottom, then left-to-right.
    public func children(of id: UUID) -> [BrowserNode] {
        (childIDs[id] ?? []).compactMap { byID[$0] }
            .sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    public var roots: [BrowserNode] {
        rootIDs.compactMap { byID[$0] }
            .sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    /// All descendants, depth first. Cycle-safe.
    public func descendants(of id: UUID) -> [UUID] {
        var result: [UUID] = []
        var visited: Set<UUID> = [id]
        var stack = childIDs[id] ?? []
        while let current = stack.popLast() {
            guard visited.insert(current).inserted else { continue }
            result.append(current)
            stack.append(contentsOf: childIDs[current] ?? [])
        }
        return result
    }

    /// Ancestors from the parent up to the root. Cycle-safe.
    public func ancestors(of id: UUID) -> [UUID] {
        var result: [UUID] = []
        var visited: Set<UUID> = [id]
        var current = parent(of: id)
        while let parent = current, visited.insert(parent).inserted {
            result.append(parent)
            current = self.parent(of: parent)
        }
        return result
    }

    public func root(of id: UUID) -> UUID { ancestors(of: id).last ?? id }

    public func depth(of id: UUID) -> Int { ancestors(of: id).count }

    /// Tabs not hidden inside a collapsed subtree. Tabs caught in a parent cycle stay visible.
    public var visibleIDs: Set<UUID> {
        var visible = Set<UUID>()
        var reached = Set<UUID>()
        var stack = rootIDs.map { ($0, true) }
        while let (id, isVisible) = stack.popLast() {
            guard reached.insert(id).inserted, let node = byID[id] else { continue }
            if isVisible { visible.insert(id) }
            let childrenVisible = isVisible && !node.isCollapsed
            stack.append(contentsOf: (childIDs[id] ?? []).map { ($0, childrenVisible) })
        }
        for id in byID.keys where !reached.contains(id) { visible.insert(id) }
        return visible
    }

    /// Root of every tab, computed in one pass.
    public var rootByID: [UUID: UUID] {
        var result: [UUID: UUID] = [:]
        for root in rootIDs {
            result[root] = root
            for id in descendants(of: root) { result[id] = root }
        }
        return result
    }

    public var childCounts: [UUID: Int] { childIDs.mapValues(\.count) }
}

// MARK: - Document queries

public extension CanvasDocument {
    var index: TreeIndex { TreeIndex(self) }

    func node(_ id: UUID) -> BrowserNode? { nodes.first { $0.id == id } }
    func nodeIndex(_ id: UUID) -> Int? { nodes.firstIndex { $0.id == id } }
    func annotation(_ id: UUID) -> Annotation? { annotations.first { $0.id == id } }
    func annotationIndex(_ id: UUID) -> Int? { annotations.firstIndex { $0.id == id } }

    /// Children of `parent` (or the roots when `parent` is nil), ordered top-to-bottom.
    func children(of parent: UUID?) -> [BrowserNode] {
        let index = self.index
        return parent.map { index.children(of: $0) } ?? index.roots
    }

    func descendants(of id: UUID) -> [UUID] { index.descendants(of: id) }
    func ancestors(of id: UUID) -> [UUID] { index.ancestors(of: id) }

    /// A node is hidden when one of its ancestors is collapsed.
    func isNodeVisible(_ id: UUID) -> Bool {
        let index = self.index
        return !index.ancestors(of: id).contains { index.byID[$0]?.isCollapsed == true }
    }

    /// All tabs not hidden inside a collapsed subtree. Linear time, safe against cycles.
    var visibleNodeIDs: Set<UUID> { index.visibleIDs }

    /// Number of direct children per tab.
    var childCounts: [UUID: Int] { index.childCounts }

    func hasChildren(_ id: UUID) -> Bool { nodes.contains { $0.parentID == id && $0.id != id } }

    /// Removes the given nodes. Children of removed nodes are re-attached to their nearest surviving ancestor.
    mutating func removeNodes(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let parents = Dictionary(nodes.map { ($0.id, $0.parentID) }, uniquingKeysWith: { first, _ in first })
        func survivingAncestor(_ start: UUID?) -> UUID? {
            var current = start
            var steps = 0
            while let id = current, ids.contains(id), steps <= parents.count {
                current = parents[id] ?? nil
                steps += 1
            }
            return current
        }
        nodes.removeAll { ids.contains($0.id) }
        for i in nodes.indices {
            if let parent = nodes[i].parentID, ids.contains(parent) {
                nodes[i].parentID = survivingAncestor(parent)
            }
        }
        // Drawings that belong to the tabs go with them.
        annotations.removeAll { $0.tabIDs.contains(where: ids.contains) }
        pruneGroups()
    }

    /// Whether `child` may be attached under `newParent` (nil = detach). Refuses cycles.
    func canReparent(_ child: UUID, to newParent: UUID?) -> Bool {
        let index = self.index
        guard index.byID[child] != nil else { return false }
        guard let newParent else { return true }
        guard newParent != child, index.byID[newParent] != nil else { return false }
        return !index.descendants(of: child).contains(newParent)
    }

    /// Attaches `child` (with its subtree) under `newParent`, or makes it a root when nil.
    @discardableResult
    mutating func reparent(_ child: UUID, to newParent: UUID?) -> Bool {
        guard canReparent(child, to: newParent), let i = nodeIndex(child) else { return false }
        nodes[i].parentID = newParent
        return true
    }

    /// Finds a frame of `size` near `preferred` that doesn't overlap any visible node, scanning along `direction`.
    func freeFrame(near preferred: CGRect, spacing: CGFloat = 60, ignoring: Set<UUID> = [],
                   direction: LayoutDirection = .down) -> CGRect {
        let visible = visibleNodeIDs
        let obstacles = nodes.filter { !ignoring.contains($0.id) && visible.contains($0.id) }.map(\.frame)
        return Placement.freeFrame(near: preferred, obstacles: obstacles, spacing: spacing, direction: direction)
    }

    /// Where a new child of `parentID` should go with the default settings.
    func frameForNewChild(of parentID: UUID, size: CGSize = BrowserNode.defaultSize) -> CGRect {
        SpawnPlanner(spawn: AppConfig.default.spawn, layout: AppConfig.default.layout)
            .frame(forChildOf: parentID, size: size, in: self)
    }
}

// MARK: - Placement

public enum Placement {
    /// Moves `preferred` along `direction` until it no longer overlaps an obstacle (with `spacing` around it).
    public static func freeFrame(near preferred: CGRect, obstacles: [CGRect], spacing: CGFloat,
                                 direction: LayoutDirection) -> CGRect {
        var candidate = preferred
        for _ in 0 ..< 1000 {
            let padded = candidate.insetBy(dx: -spacing / 2 + 0.01, dy: -spacing / 2 + 0.01)
            guard let hit = obstacles.first(where: { $0.intersects(padded) }) else { return candidate }
            switch direction {
            case .down: candidate.origin.y = hit.maxY + spacing
            case .up: candidate.origin.y = hit.minY - spacing - candidate.height
            case .right: candidate.origin.x = hit.maxX + spacing
            case .left: candidate.origin.x = hit.minX - spacing - candidate.width
            }
        }
        return candidate
    }

    /// Searches outward from `preferred` in both directions along `axis` and returns the closest free frame.
    public static func nearestFreeFrame(near preferred: CGRect, obstacles: [CGRect], spacing: CGFloat,
                                        vertical: Bool) -> CGRect {
        let forward = freeFrame(near: preferred, obstacles: obstacles, spacing: spacing, direction: vertical ? .down : .right)
        let backward = freeFrame(near: preferred, obstacles: obstacles, spacing: spacing, direction: vertical ? .up : .left)
        let forwardDistance = forward.origin.distance(to: preferred.origin)
        let backwardDistance = backward.origin.distance(to: preferred.origin)
        return backwardDistance < forwardDistance ? backward : forward
    }
}
