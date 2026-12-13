import CoreGraphics
import Foundation

// MARK: - Tree queries

public extension CanvasDocument {
    func node(_ id: UUID) -> BrowserNode? { nodes.first { $0.id == id } }
    func nodeIndex(_ id: UUID) -> Int? { nodes.firstIndex { $0.id == id } }
    func annotation(_ id: UUID) -> Annotation? { annotations.first { $0.id == id } }
    func annotationIndex(_ id: UUID) -> Int? { annotations.firstIndex { $0.id == id } }

    /// Children of `parent` (or the roots when `parent` is nil), ordered top-to-bottom.
    func children(of parent: UUID?) -> [BrowserNode] {
        let ids = Set(nodes.map(\.id))
        return nodes
            .filter { node in
                if let parent { return node.parentID == parent }
                return node.parentID.map { !ids.contains($0) } ?? true
            }
            .sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    func descendants(of id: UUID) -> [UUID] {
        var result: [UUID] = []
        var stack = [id]
        while let current = stack.popLast() {
            for child in nodes where child.parentID == current {
                result.append(child.id)
                stack.append(child.id)
            }
        }
        return result
    }

    func ancestors(of id: UUID) -> [UUID] {
        var result: [UUID] = []
        var current = node(id)?.parentID
        var guardCount = 0
        while let parent = current, let parentNode = node(parent), guardCount < nodes.count {
            result.append(parent)
            current = parentNode.parentID
            guardCount += 1
        }
        return result
    }

    /// A node is hidden when one of its ancestors is collapsed.
    func isNodeVisible(_ id: UUID) -> Bool {
        !ancestors(of: id).contains { node($0)?.isCollapsed == true }
    }

    /// All tabs not hidden inside a collapsed subtree. Linear time, safe against cycles.
    var visibleNodeIDs: Set<UUID> {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var memo: [UUID: Bool] = [:]
        func visible(_ id: UUID, depth: Int) -> Bool {
            if let known = memo[id] { return known }
            guard depth <= nodes.count, let parentID = byID[id]?.parentID, let parent = byID[parentID] else {
                memo[id] = true
                return true
            }
            let result = !parent.isCollapsed && visible(parentID, depth: depth + 1)
            memo[id] = result
            return result
        }
        return Set(nodes.map(\.id).filter { visible($0, depth: 0) })
    }

    /// Number of direct children per tab.
    var childCounts: [UUID: Int] {
        nodes.reduce(into: [:]) { counts, node in
            if let parent = node.parentID { counts[parent, default: 0] += 1 }
        }
    }

    func hasChildren(_ id: UUID) -> Bool { nodes.contains { $0.parentID == id } }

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
    }

    /// Finds a frame of `size` near `preferred` that doesn't overlap any visible node, scanning downwards.
    func freeFrame(near preferred: CGRect, spacing: CGFloat = 60, ignoring: Set<UUID> = []) -> CGRect {
        let obstacles = nodes.filter { !ignoring.contains($0.id) && isNodeVisible($0.id) }.map(\.frame)
        var candidate = preferred
        for _ in 0 ..< 200 {
            let padded = candidate.insetBy(dx: -spacing / 2, dy: -spacing / 2)
            guard let hit = obstacles.first(where: { $0.intersects(padded) }) else { return candidate }
            candidate.origin.y = hit.maxY + spacing
        }
        return candidate
    }

    /// Where a new child of `parentID` should go: to the right of the parent, below existing siblings.
    func frameForNewChild(of parentID: UUID, size: CGSize = BrowserNode.defaultSize, horizontalGap: CGFloat = 140) -> CGRect {
        guard let parent = node(parentID) else { return CGRect(origin: .zero, size: size) }
        let siblings = children(of: parentID)
        let x = siblings.map(\.frame.minX).min() ?? (parent.frame.maxX + horizontalGap)
        let y = siblings.last.map { $0.frame.maxY + 60 } ?? parent.frame.minY
        return freeFrame(near: CGRect(x: x, y: y, width: size.width, height: size.height), ignoring: [parentID])
    }
}

// MARK: - Automatic layout

/// A tidy left-to-right tree layout. Each subtree occupies a horizontal band; parents are centered
/// vertically on their children. Standalone tabs without children are arranged in a grid below.
public struct TreeLayout: Sendable {
    public var horizontalGap: CGFloat
    public var verticalGap: CGFloat
    public var treeGap: CGFloat

    public init(horizontalGap: CGFloat = 160, verticalGap: CGFloat = 120, treeGap: CGFloat = 220) {
        self.horizontalGap = horizontalGap
        self.verticalGap = verticalGap
        self.treeGap = treeGap
    }

    /// Computes new frames for the trees rooted at `rootIDs` (all trees when nil).
    /// Only changed frames are returned. Hidden descendants of collapsed nodes move with their ancestor.
    public func layout(_ document: CanvasDocument, roots rootIDs: Set<UUID>? = nil) -> [UUID: CGRect] {
        let byID = Dictionary(document.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var childMap: [UUID: [BrowserNode]] = [:]
        for node in document.nodes {
            childMap[node.id] = node.isCollapsed ? [] : document.children(of: node.id)
        }
        let allRoots = document.children(of: nil)
        let roots = rootIDs.map { ids in allRoots.filter { ids.contains($0.id) } } ?? allRoots
        guard !roots.isEmpty else { return [:] }

        var heights: [UUID: CGFloat] = [:]
        func subtreeHeight(_ node: BrowserNode) -> CGFloat {
            if let h = heights[node.id] { return h }
            let kids = childMap[node.id] ?? []
            let kidsHeight = kids.map(subtreeHeight).reduce(0, +) + verticalGap * CGFloat(max(kids.count - 1, 0))
            let h = max(node.frame.height, kidsHeight)
            heights[node.id] = h
            return h
        }

        var result: [UUID: CGRect] = [:]
        func place(_ node: BrowserNode, x: CGFloat, top: CGFloat) {
            let h = subtreeHeight(node)
            result[node.id] = CGRect(x: x, y: top + (h - node.frame.height) / 2, width: node.frame.width, height: node.frame.height)
            let kids = childMap[node.id] ?? []
            let kidsHeight = kids.map(subtreeHeight).reduce(0, +) + verticalGap * CGFloat(max(kids.count - 1, 0))
            var y = top + (h - kidsHeight) / 2
            for kid in kids {
                place(kid, x: x + node.frame.width + horizontalGap, top: y)
                y += subtreeHeight(kid) + verticalGap
            }
        }

        let trees = roots.filter { !(childMap[$0.id] ?? []).isEmpty }
        let singles = roots.filter { (childMap[$0.id] ?? []).isEmpty }
        // Anchor at the top of the topmost subtree band so repeated layouts are stable.
        let bandTops = roots.map { $0.frame.minY - (subtreeHeight($0) - $0.frame.height) / 2 }
        let anchor = CGPoint(x: roots.map(\.frame.minX).min() ?? 0, y: bandTops.min() ?? 0)

        var cursorY = anchor.y
        for root in trees {
            place(root, x: anchor.x, top: cursorY)
            cursorY += subtreeHeight(root) + treeGap
        }

        if !singles.isEmpty {
            let columns = max(1, Int(ceil(sqrt(Double(singles.count)))))
            var rowTop = cursorY
            for rowStart in stride(from: 0, to: singles.count, by: columns) {
                let row = singles[rowStart ..< min(rowStart + columns, singles.count)]
                var x = anchor.x
                for node in row {
                    result[node.id] = CGRect(origin: CGPoint(x: x, y: rowTop), size: node.frame.size)
                    x += node.frame.width + horizontalGap / 2
                }
                rowTop += (row.map(\.frame.height).max() ?? 0) + verticalGap
            }
        }

        // Hidden descendants of collapsed nodes follow their collapsed ancestor.
        for (id, frame) in result {
            guard let node = byID[id], node.isCollapsed else { continue }
            let delta = frame.origin - node.frame.origin
            for hidden in document.descendants(of: id) {
                if let hiddenNode = byID[hidden] {
                    result[hidden] = hiddenNode.frame.translated(by: delta)
                }
            }
        }

        return result.filter { id, frame in byID[id]?.frame != frame }
    }
}
