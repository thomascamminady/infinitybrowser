import CoreGraphics
import Foundation

/// Automatic layout of the tab forest.
///
/// - `tree`: a layered tidy tree growing in `direction`; parents are centered on (or aligned with) their children.
/// - `mindmap`: like `tree`, but the root's children are split evenly on both sides of the root.
/// - `radial`: the root sits in the middle and every generation forms a ring around it.
///
/// All modes are idempotent (laying out a laid-out forest changes nothing) because the order of
/// children is read from their current positions and the layout preserves that order.
/// Childless standalone tabs are arranged in a grid after the trees. Laying out only some trees
/// moves the others aside where they would overlap.
public struct TreeLayout: Sendable, Equatable {
    public var mode: LayoutMode
    public var direction: LayoutDirection
    public var siblingGap: CGFloat
    public var levelGap: CGFloat
    public var treeGap: CGFloat
    public var parentAlignment: ParentAlignment

    public init(mode: LayoutMode = .tree, direction: LayoutDirection = .right, siblingGap: CGFloat = 120,
                levelGap: CGFloat = 160, treeGap: CGFloat = 220, parentAlignment: ParentAlignment = .center) {
        self.mode = mode
        self.direction = direction
        self.siblingGap = siblingGap
        self.levelGap = levelGap
        self.treeGap = treeGap
        self.parentAlignment = parentAlignment
    }

    /// Computes new frames for the trees rooted at `rootIDs` (all trees when nil).
    /// Only frames that change are returned. Hidden descendants of collapsed tabs move with them.
    public func layout(_ document: CanvasDocument, roots rootIDs: Set<UUID>? = nil) -> [UUID: CGRect] {
        layout(TreeIndex(document), roots: rootIDs)
    }

    public func layout(_ index: TreeIndex, roots rootIDs: Set<UUID>? = nil) -> [UUID: CGRect] {
        var engine = Engine(layout: self, index: index)
        return engine.run(rootIDs: rootIDs)
    }
}

// MARK: - Axes

/// Maps between world rects and an abstract (main, cross) system: `main` is the direction
/// children grow in, `cross` is the direction siblings stack in.
struct LayoutAxes {
    let vertical: Bool
    /// +1 when children grow towards larger coordinates (right/down).
    let sign: CGFloat

    init(_ direction: LayoutDirection) {
        vertical = direction == .down || direction == .up
        sign = direction == .right || direction == .down ? 1 : -1
    }

    func main(_ size: CGSize) -> CGFloat { vertical ? size.height : size.width }
    func cross(_ size: CGSize) -> CGFloat { vertical ? size.width : size.height }
    func mainStart(_ r: CGRect) -> CGFloat { vertical ? r.minY : r.minX }
    func mainEnd(_ r: CGRect) -> CGFloat { vertical ? r.maxY : r.maxX }
    func mainMid(_ r: CGRect) -> CGFloat { vertical ? r.midY : r.midX }
    func crossStart(_ r: CGRect) -> CGFloat { vertical ? r.minX : r.minY }
    func crossEnd(_ r: CGRect) -> CGFloat { vertical ? r.maxX : r.maxY }

    func rect(mainStart: CGFloat, crossStart: CGFloat, size: CGSize) -> CGRect {
        vertical ? CGRect(x: crossStart, y: mainStart, width: size.width, height: size.height)
            : CGRect(x: mainStart, y: crossStart, width: size.width, height: size.height)
    }

    func offset(main: CGFloat, cross: CGFloat) -> CGPoint {
        vertical ? CGPoint(x: cross, y: main) : CGPoint(x: main, y: cross)
    }
}

// MARK: - Engine

private struct Engine {
    let layout: TreeLayout
    let index: TreeIndex
    let axes: LayoutAxes
    var extents: [UUID: CGFloat] = [:]

    init(layout: TreeLayout, index: TreeIndex) {
        self.layout = layout
        self.index = index
        axes = LayoutAxes(layout.direction)
    }

    /// A laid-out tree in coordinates relative to an arbitrary origin.
    struct Block {
        var frames: [UUID: CGRect]
        var root: UUID
    }

    func size(_ id: UUID) -> CGSize { index.byID[id]?.frame.size ?? .zero }
    func frame(_ id: UUID) -> CGRect { index.byID[id]?.frame ?? .zero }

    /// Visible children (collapsed tabs are leaves), ordered along the cross axis.
    func kids(_ id: UUID) -> [UUID] {
        guard let node = index.byID[id], !node.isCollapsed else { return [] }
        return (index.childIDs[id] ?? []).sorted { a, b in
            let fa = frame(a), fb = frame(b)
            let ka = (axes.crossStart(fa), axes.sign * axes.mainStart(fa))
            let kb = (axes.crossStart(fb), axes.sign * axes.mainStart(fb))
            return ka != kb ? ka < kb : a.uuidString < b.uuidString
        }
    }

    /// Where a root's reference point sits along the main axis; blocks are aligned on it.
    func mainRef(_ r: CGRect) -> CGFloat {
        switch layout.mode {
        case .tree: axes.sign > 0 ? axes.mainStart(r) : axes.mainEnd(r)
        case .mindmap, .radial: axes.mainMid(r)
        }
    }

    mutating func run(rootIDs: Set<UUID>?) -> [UUID: CGRect] {
        let allRoots = index.rootIDs.sorted { a, b in
            let fa = frame(a), fb = frame(b)
            let ka = (axes.crossStart(fa), axes.sign * axes.mainStart(fa))
            let kb = (axes.crossStart(fb), axes.sign * axes.mainStart(fb))
            return ka != kb ? ka < kb : a.uuidString < b.uuidString
        }
        let roots = rootIDs.map { ids in allRoots.filter { ids.contains($0) } } ?? allRoots
        guard !roots.isEmpty else { return [:] }

        let treeRoots = roots.filter { !kids($0).isEmpty }
        var singles = roots.filter { kids($0).isEmpty }
        var blocks: [Block] = []
        for root in treeRoots {
            switch layout.mode {
            case .tree: blocks.append(treeBlock(root))
            case .mindmap: blocks.append(mindmapBlock(root))
            case .radial: blocks.append(radialBlock(root))
            }
        }

        // Anchor: the main-axis reference of the roots and the cross-axis top of the topmost band.
        var anchorMain = CGFloat.infinity
        var anchorCross = CGFloat.infinity
        for block in blocks {
            let rootRelative = block.frames[block.root]!
            let bounds = (block.frames.values.unionRect ?? .zero)
            let current = frame(block.root)
            anchorCross = min(anchorCross, axes.crossStart(current) - (axes.crossStart(rootRelative) - axes.crossStart(bounds)))
            anchorMain = layout.mode == .tree && axes.sign < 0 ? anchorMain : min(anchorMain, mainRef(current))
        }
        for single in singles {
            anchorCross = min(anchorCross, axes.crossStart(frame(single)))
            if !(layout.mode == .tree && axes.sign < 0) { anchorMain = min(anchorMain, mainRef(frame(single))) }
        }
        if layout.mode == .tree, axes.sign < 0 {
            anchorMain = roots.map { mainRef(frame($0)) }.max() ?? 0
        }

        var result: [UUID: CGRect] = [:]
        var cursor = anchorCross
        for block in blocks {
            let rootRelative = block.frames[block.root]!
            let bounds = (block.frames.values.unionRect ?? .zero)
            let delta = axes.offset(main: anchorMain - mainRef(rootRelative), cross: cursor - axes.crossStart(bounds))
            for (id, rect) in block.frames { result[id] = rect.translated(by: delta) }
            cursor += (axes.crossEnd(bounds) - axes.crossStart(bounds)) + layout.treeGap
        }

        // Childless standalone tabs: a grid after the trees.
        // Rows run backwards only for left/up trees; sort in the order the grid is filled so re-layout is stable.
        let backwards = layout.mode == .tree && axes.sign < 0
        let rowSign: CGFloat = backwards ? -1 : 1
        singles.sort { a, b in
            let fa = frame(a), fb = frame(b)
            let ka = (axes.crossStart(fa), rowSign * axes.mainStart(fa))
            let kb = (axes.crossStart(fb), rowSign * axes.mainStart(fb))
            return ka != kb ? ka < kb : a.uuidString < b.uuidString
        }
        if !singles.isEmpty {
            let columns = max(1, Int(ceil(Double(singles.count).squareRoot())))
            var rowTop = cursor
            for rowStart in stride(from: 0, to: singles.count, by: columns) {
                let row = singles[rowStart ..< min(rowStart + columns, singles.count)]
                var position = anchorMain
                for (i, id) in row.enumerated() {
                    let s = size(id)
                    let m = axes.main(s)
                    let start: CGFloat
                    if backwards {
                        start = position - m
                        position = start - layout.siblingGap
                    } else {
                        start = i == 0 && layout.mode != .tree ? position - m / 2 : position
                        position = start + m + layout.siblingGap
                    }
                    result[id] = axes.rect(mainStart: start, crossStart: rowTop, size: s)
                }
                rowTop += (row.map { axes.cross(size($0)) }.max() ?? 0) + layout.siblingGap
            }
        }

        // Hidden descendants of collapsed tabs follow their collapsed ancestor.
        for (id, rect) in result {
            guard let node = index.byID[id], node.isCollapsed else { continue }
            let delta = rect.origin - node.frame.origin
            for hidden in index.descendants(of: id) where result[hidden] == nil {
                if let hiddenNode = index.byID[hidden] { result[hidden] = hiddenNode.frame.translated(by: delta) }
            }
        }

        if rootIDs != nil { makeRoom(&result, laidOut: roots) }

        return result.filter { id, rect in
            guard let old = index.byID[id]?.frame else { return false }
            return abs(old.minX - rect.minX) > 0.5 || abs(old.minY - rect.minY) > 0.5
        }
    }

    // MARK: Other trees

    /// Laying out some trees mustn't drop them onto the others. A tree the new layout would overlap
    /// moves aside along the cross axis (the way siblings stack), away from the laid-out trees, and
    /// pushes the next one if it has to. Trees that don't touch anything stay where they are.
    func makeRoom(_ result: inout [UUID: CGRect], laidOut roots: [UUID]) {
        let laidOut = Set(roots)
        let others = index.rootIDs.filter { !laidOut.contains($0) }
        guard !others.isEmpty else { return }
        let visible = index.visibleIDs
        func members(_ root: UUID) -> [UUID] { [root] + index.descendants(of: root) }
        func bounds(_ root: UUID) -> CGRect? {
            members(root).filter { visible.contains($0) }.compactMap { result[$0] ?? index.byID[$0]?.frame }.unionRect
        }

        let placed = roots.compactMap(bounds)
        guard let all = placed.unionRect else { return }
        let pivot = (axes.crossStart(all) + axes.crossEnd(all)) / 2
        let gap = layout.treeGap
        func collides(_ a: CGRect, _ b: CGRect) -> Bool {
            axes.mainStart(a) < axes.mainEnd(b) + gap && axes.mainStart(b) < axes.mainEnd(a) + gap
                && axes.crossStart(a) < axes.crossEnd(b) + gap && axes.crossStart(b) < axes.crossEnd(a) + gap
        }

        var trees = others.compactMap { root in bounds(root).map { (root: root, bounds: $0) } }
        trees.sort { axes.crossStart($0.bounds) < axes.crossStart($1.bounds) }
        let after = trees.filter { (axes.crossStart($0.bounds) + axes.crossEnd($0.bounds)) / 2 >= pivot }
        let before = trees.filter { (axes.crossStart($0.bounds) + axes.crossEnd($0.bounds)) / 2 < pivot }.reversed()

        var obstacles = placed
        func push(_ tree: (root: UUID, bounds: CGRect), forward: Bool) {
            var shift: CGFloat = 0
            var moved = tree.bounds
            // Each step clears one obstacle and only ever moves further out, so this ends.
            while let hit = obstacles.first(where: { collides($0, moved) }) {
                shift = forward ? axes.crossEnd(hit) + gap - axes.crossStart(tree.bounds)
                    : axes.crossStart(hit) - gap - axes.crossEnd(tree.bounds)
                moved = tree.bounds.translated(by: axes.offset(main: 0, cross: shift))
            }
            obstacles.append(moved)
            guard shift != 0 else { return }
            let delta = axes.offset(main: 0, cross: shift)
            for id in members(tree.root) {
                if let rect = result[id] ?? index.byID[id]?.frame { result[id] = rect.translated(by: delta) }
            }
        }
        for tree in after { push(tree, forward: true) }
        for tree in before { push(tree, forward: false) }
    }

    // MARK: Tree

    /// Cross-axis extent of the subtree under `id`.
    mutating func extent(_ id: UUID) -> CGFloat {
        if let known = extents[id] { return known }
        let children = kids(id)
        var total: CGFloat = 0
        for child in children { total += extent(child) }
        total += layout.siblingGap * CGFloat(max(children.count - 1, 0))
        let value = max(axes.cross(size(id)), total)
        extents[id] = value
        return value
    }

    mutating func kidsExtent(_ children: [UUID]) -> CGFloat {
        var total: CGFloat = 0
        for child in children { total += extent(child) }
        return total + layout.siblingGap * CGFloat(max(children.count - 1, 0))
    }

    /// Largest main-axis size per depth below `root`, for one side.
    func columnSizes(_ firstLevel: [UUID]) -> [CGFloat] {
        var sizes: [CGFloat] = []
        var level = firstLevel
        var visited = Set<UUID>()
        while !level.isEmpty {
            sizes.append(level.map { axes.main(size($0)) }.max() ?? 0)
            var next: [UUID] = []
            for id in level where visited.insert(id).inserted { next.append(contentsOf: kids(id)) }
            level = next
        }
        return sizes
    }

    /// Places `children` (and their subtrees) as a stack starting at `top`, with depth-1 nodes'
    /// near edge at `edge`, growing in `sign` direction along the main axis.
    mutating func placeStack(_ children: [UUID], top: CGFloat, edge: CGFloat, sign: CGFloat,
                             columns: [CGFloat], depth: Int, into frames: inout [UUID: CGRect]) {
        var cursor = top
        for child in children {
            placeSubtree(child, top: cursor, edge: edge, sign: sign, columns: columns, depth: depth, into: &frames)
            cursor += extent(child) + layout.siblingGap
        }
    }

    mutating func placeSubtree(_ id: UUID, top: CGFloat, edge: CGFloat, sign: CGFloat,
                               columns: [CGFloat], depth: Int, into frames: inout [UUID: CGRect]) {
        let s = size(id)
        let ext = extent(id)
        let crossStart = layout.parentAlignment == .center ? top + (ext - axes.cross(s)) / 2 : top
        let mainStart = sign > 0 ? edge : edge - axes.main(s)
        frames[id] = axes.rect(mainStart: mainStart, crossStart: crossStart, size: s)

        let children = kids(id)
        guard !children.isEmpty else { return }
        let column = depth < columns.count ? columns[depth] : axes.main(s)
        let childEdge = edge + sign * (column + layout.levelGap)
        let total = kidsExtent(children)
        let childTop = layout.parentAlignment == .center ? top + (ext - total) / 2 : top
        placeStack(children, top: childTop, edge: childEdge, sign: sign, columns: columns, depth: depth + 1, into: &frames)
    }

    mutating func treeBlock(_ root: UUID) -> Block {
        var frames: [UUID: CGRect] = [:]
        let columns = columnSizes([root])
        placeSubtree(root, top: 0, edge: 0, sign: axes.sign, columns: columns, depth: 0, into: &frames)
        return Block(frames: frames, root: root)
    }

    // MARK: Mind map

    /// Splits the root's children into the primary side (towards `direction`) and the opposite side.
    /// The order is read clockwise (primary top→bottom, then opposite bottom→top) so it survives re-layout.
    mutating func mindmapSides(_ root: UUID) -> (primary: [UUID], secondary: [UUID]) {
        let rootMid = axes.mainMid(frame(root))
        let children = kids(root)
        let primary = children.filter { axes.sign * (axes.mainMid(frame($0)) - rootMid) >= 0 }
        let secondary = children.filter { axes.sign * (axes.mainMid(frame($0)) - rootMid) < 0 }.reversed()
        let sequence = primary + secondary
        let weights = sequence.map { extent($0) }
        let total = weights.reduce(0, +)
        var best = sequence.count
        var bestDifference = CGFloat.infinity
        var running: CGFloat = 0
        for k in 0 ... sequence.count {
            if k > 0 { running += weights[k - 1] }
            let difference = abs(running - (total - running))
            if difference <= bestDifference + 0.001 {
                if difference < bestDifference - 0.001 || k > best || best == sequence.count {
                    best = k
                }
                bestDifference = min(bestDifference, difference)
            }
        }
        return (Array(sequence[..<best]), Array(sequence[best...]).reversed())
    }

    mutating func mindmapBlock(_ root: UUID) -> Block {
        var frames: [UUID: CGRect] = [:]
        let s = size(root)
        let (primary, secondary) = mindmapSides(root)
        let primaryExtent = kidsExtent(primary)
        let secondaryExtent = kidsExtent(secondary)
        let ext = max(axes.cross(s), primaryExtent, secondaryExtent)
        frames[root] = axes.rect(mainStart: 0, crossStart: (ext - axes.cross(s)) / 2, size: s)

        let rootMain = axes.main(s)
        if !primary.isEmpty {
            let edge = axes.sign > 0 ? rootMain + layout.levelGap : -layout.levelGap
            placeStack(primary, top: (ext - primaryExtent) / 2, edge: edge, sign: axes.sign,
                       columns: columnSizes(primary), depth: 0, into: &frames)
        }
        if !secondary.isEmpty {
            let edge = axes.sign > 0 ? -layout.levelGap : rootMain + layout.levelGap
            placeStack(secondary, top: (ext - secondaryExtent) / 2, edge: edge, sign: -axes.sign,
                       columns: columnSizes(secondary), depth: 0, into: &frames)
        }
        return Block(frames: frames, root: root)
    }

    // MARK: Radial

    mutating func radialBlock(_ root: UUID) -> Block {
        let rootFrame = frame(root)
        let center = CGPoint(x: rootFrame.midX, y: rootFrame.midY)
        let directionAngle: CGFloat = switch layout.direction {
        case .right: 0
        case .down: .pi / 2
        case .left: .pi
        case .up: -.pi / 2
        }
        let start = directionAngle - .pi

        func angle(_ id: UUID) -> CGFloat {
            let f = frame(id)
            var a = atan2(f.midY - center.y, f.midX - center.x) - start
            while a < 0 { a += 2 * .pi }
            while a >= 2 * .pi { a -= 2 * .pi }
            return a
        }
        func radialKids(_ id: UUID) -> [UUID] {
            kids(id).sorted { a, b in
                let aa = angle(a), ab = angle(b)
                return aa != ab ? aa < ab : a.uuidString < b.uuidString
            }
        }

        // Leaf counts decide how much of the circle each subtree gets.
        var leaves: [UUID: Int] = [:]
        func leafCount(_ id: UUID, _ visited: inout Set<UUID>) -> Int {
            guard visited.insert(id).inserted else { return 0 }
            let children = kids(id)
            let count = children.isEmpty ? 1 : children.reduce(0) { $0 + leafCount($1, &visited) }
            leaves[id] = count
            return count
        }
        var visited = Set<UUID>()
        _ = leafCount(root, &visited)

        // Wedges and depths, breadth first.
        struct Slot { var id: UUID; var depth: Int; var from: CGFloat; var span: CGFloat }
        var slots: [Slot] = []
        var queue = [Slot(id: root, depth: 0, from: 0, span: 2 * .pi)]
        var head = 0
        while head < queue.count {
            let slot = queue[head]
            head += 1
            slots.append(slot)
            let children = radialKids(slot.id)
            let total = CGFloat(max(leaves[slot.id] ?? 1, 1))
            var from = slot.from
            for child in children {
                let span = slot.span * CGFloat(leaves[child] ?? 1) / total
                queue.append(Slot(id: child, depth: slot.depth + 1, from: from, span: span))
                from += span
            }
        }

        func halfDiagonal(_ id: UUID) -> CGFloat {
            let s = size(id)
            return (s.width * s.width + s.height * s.height).squareRoot() / 2
        }
        let maxDepth = slots.map(\.depth).max() ?? 0
        var radii = [CGFloat](repeating: 0, count: maxDepth + 1)
        for depth in 1 ... max(maxDepth, 1) where depth <= maxDepth {
            let previous = slots.filter { $0.depth == depth - 1 }.map { halfDiagonal($0.id) }.max() ?? 0
            let ring = slots.filter { $0.depth == depth }
            let current = ring.map { halfDiagonal($0.id) }.max() ?? 0
            var radius = radii[depth - 1] + previous + layout.levelGap + current
            for slot in ring {
                let needed = 2 * halfDiagonal(slot.id) + layout.siblingGap
                let chord = 2 * sin(min(slot.span, .pi) / 2)
                if chord > 0.0001 { radius = max(radius, needed / chord) }
            }
            radii[depth] = radius
        }

        var frames: [UUID: CGRect] = [:]
        for slot in slots {
            let s = size(slot.id)
            if slot.depth == 0 {
                frames[slot.id] = rootFrame
                continue
            }
            let theta = start + slot.from + slot.span / 2
            let c = CGPoint(x: center.x + radii[slot.depth] * cos(theta), y: center.y + radii[slot.depth] * sin(theta))
            frames[slot.id] = CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
        }
        return Block(frames: frames, root: root)
    }
}
