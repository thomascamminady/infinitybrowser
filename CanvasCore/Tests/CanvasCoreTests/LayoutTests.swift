import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct LayoutTests {
    static let allConfigurations: [(LayoutMode, LayoutDirection)] = LayoutMode.allCases.flatMap { mode in
        LayoutDirection.allCases.map { (mode, $0) }
    }

    @Test func treeRightPlacesChildrenInColumns() {
        let (doc, root, a, b, c) = Fixtures.smallTree()
        let layout = TreeLayout(siblingGap: 20, levelGap: 50, treeGap: 100)
        let frames = Fixtures.applying(layout.layout(doc), to: doc).index.byID.mapValues(\.frame)
        #expect(frames[a]!.minX == frames[root]!.maxX + 50)
        #expect(frames[b]!.minX == frames[root]!.maxX + 50)
        #expect(frames[c]!.minX == frames[a]!.maxX + 50)
        #expect(frames[a]!.maxY + 20 <= frames[b]!.minY)
        // The root is centered on its children.
        #expect(abs(frames[root]!.midY - (frames[a]!.minY + frames[b]!.maxY) / 2) < 1e-9)
    }

    @Test func startAlignmentPutsParentsAtTheTop() {
        let (doc, root, a, _, _) = Fixtures.smallTree()
        let layout = TreeLayout(siblingGap: 20, levelGap: 50, parentAlignment: .start)
        let frames = Fixtures.applying(layout.layout(doc), to: doc).index.byID.mapValues(\.frame)
        #expect(frames[root]!.minY == frames[a]!.minY)
    }

    @Test(arguments: LayoutDirection.allCases)
    func treeGrowsInTheConfiguredDirection(direction: LayoutDirection) {
        let (doc, root, a, b, c) = Fixtures.smallTree()
        let layout = TreeLayout(direction: direction, siblingGap: 20, levelGap: 50)
        let frames = Fixtures.applying(layout.layout(doc), to: doc).index.byID.mapValues(\.frame)
        for (parent, child) in [(root, a), (root, b), (a, c)] {
            let p = frames[parent]!, k = frames[child]!
            switch direction {
            case .right: #expect(k.minX == p.maxX + 50)
            case .left: #expect(k.maxX == p.minX - 50)
            case .down: #expect(k.minY == p.maxY + 50)
            case .up: #expect(k.maxY == p.minY - 50)
            }
        }
    }

    @Test(arguments: allConfigurations)
    func layoutsNeverOverlap(mode: LayoutMode, direction: LayoutDirection) {
        for seed in UInt64(1) ... 12 {
            let doc = Fixtures.randomForest(seed: seed, count: 40, trees: 3, collapseSome: seed.isMultiple(of: 3))
            let layout = TreeLayout(mode: mode, direction: direction, siblingGap: 40, levelGap: 80, treeGap: 120)
            let result = Fixtures.applying(layout.layout(doc), to: doc)
            let overlaps = Fixtures.overlaps(in: result)
            #expect(overlaps.isEmpty, "seed \(seed): \(overlaps.count) overlapping pairs")
        }
    }

    @Test(arguments: allConfigurations)
    func layoutsAreIdempotent(mode: LayoutMode, direction: LayoutDirection) {
        for seed in UInt64(1) ... 12 {
            let doc = Fixtures.randomForest(seed: seed, count: 30, trees: 2 + Int(seed % 3), collapseSome: seed.isMultiple(of: 2))
            let layout = TreeLayout(mode: mode, direction: direction)
            let once = Fixtures.applying(layout.layout(doc), to: doc)
            let twice = layout.layout(once)
            #expect(twice.isEmpty, "seed \(seed): \(twice.count) tabs moved on the second run")
        }
    }

    @Test(arguments: allConfigurations)
    func layoutsKeepSizesAndMoveEveryTabTogetherWithItsCollapsedAncestor(mode: LayoutMode, direction: LayoutDirection) {
        var (doc, root, a, _, c) = Fixtures.smallTree()
        doc.nodes[doc.nodeIndex(a)!].isCollapsed = true
        let before = doc.index.byID.mapValues(\.frame)
        let after = Fixtures.applying(TreeLayout(mode: mode, direction: direction).layout(doc), to: doc).index.byID.mapValues(\.frame)
        for (id, frame) in after { #expect(frame.size == before[id]!.size) }
        let delta = after[a]!.origin - before[a]!.origin
        #expect(after[c]!.origin == before[c]!.origin + delta)
        _ = root
    }

    @Test func mindmapSplitsChildrenAcrossBothSides() {
        let root = BrowserNode(frame: CGRect(x: 0, y: 0, width: 100, height: 80))
        let kids = (0 ..< 6).map { i in
            BrowserNode(parentID: root.id, frame: CGRect(x: 300, y: CGFloat(i) * 200, width: 100, height: 80))
        }
        let doc = CanvasDocument(nodes: [root] + kids)
        let result = Fixtures.applying(TreeLayout(mode: .mindmap).layout(doc), to: doc)
        let rootFrame = result.node(root.id)!.frame
        let right = kids.filter { result.node($0.id)!.frame.minX > rootFrame.maxX }
        let left = kids.filter { result.node($0.id)!.frame.maxX < rootFrame.minX }
        #expect(right.count == 3 && left.count == 3)
        // The first children (top of the right column) stay on the right, in order.
        #expect(right.map(\.id) == kids.prefix(3).map(\.id))
    }

    @Test func radialPutsGenerationsOnRings() {
        let root = BrowserNode(frame: CGRect(x: 0, y: 0, width: 100, height: 80))
        let kids = (0 ..< 5).map { i in BrowserNode(parentID: root.id, frame: CGRect(x: 300, y: CGFloat(i) * 200, width: 100, height: 80)) }
        let grandkids = kids.map { BrowserNode(parentID: $0.id, frame: CGRect(x: 600, y: $0.frame.minY, width: 100, height: 80)) }
        let doc = CanvasDocument(nodes: [root] + kids + grandkids)
        let result = Fixtures.applying(TreeLayout(mode: .radial).layout(doc), to: doc)
        let center = result.node(root.id)!.frame.center
        let r1 = kids.map { result.node($0.id)!.frame.center.distance(to: center) }
        let r2 = grandkids.map { result.node($0.id)!.frame.center.distance(to: center) }
        #expect(r1.allSatisfy { abs($0 - r1[0]) < 0.001 })
        #expect(r2.allSatisfy { abs($0 - r2[0]) < 0.001 })
        #expect(r2[0] > r1[0])
        #expect(result.node(root.id)!.frame == root.frame)
    }

    @Test func standaloneTabsFormAGridAfterTheTrees() {
        let (tree, _, _, _, _) = Fixtures.smallTree()
        let singles = (0 ..< 4).map { BrowserNode(frame: CGRect(x: CGFloat($0) * 37, y: -500 + CGFloat($0) * 11, width: 100, height: 80)) }
        let doc = CanvasDocument(nodes: tree.nodes + singles)
        let result = Fixtures.applying(TreeLayout().layout(doc), to: doc)
        let treeBottom = tree.nodes.map { result.node($0.id)!.frame.maxY }.max()!
        for single in singles { #expect(result.node(single.id)!.frame.minY > treeBottom) }
        #expect(Fixtures.overlaps(in: result).isEmpty)
    }

    @Test func layingOutOneTreeLeavesOthersAlone() {
        let doc = Fixtures.randomForest(seed: 7, count: 20, trees: 3)
        let firstRoot = doc.index.rootIDs[0]
        let changed = TreeLayout().layout(doc, roots: [firstRoot])
        let tree = Set([firstRoot] + doc.descendants(of: firstRoot))
        #expect(Set(changed.keys).isSubset(of: tree))
    }

    @Test func emptyDocumentHasNoLayout() {
        #expect(TreeLayout().layout(CanvasDocument()).isEmpty)
    }
}
