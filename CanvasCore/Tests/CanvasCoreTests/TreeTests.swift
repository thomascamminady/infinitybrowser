import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct TreeTests {
    @Test func queriesRelationships() {
        let (doc, root, a, b, c) = Fixtures.smallTree()
        #expect(doc.children(of: root).map(\.id) == [a, b])
        #expect(Set(doc.descendants(of: root)) == [a, b, c])
        #expect(doc.ancestors(of: c) == [a, root])
        #expect(doc.children(of: nil).map(\.id) == [root])
        let index = doc.index
        #expect(index.root(of: c) == root)
        #expect(index.depth(of: c) == 2)
        #expect(index.rootByID[b] == root)
        #expect(index.childCounts[root] == 2)
    }

    @Test func collapsingHidesDescendants() {
        var (doc, root, a, b, c) = Fixtures.smallTree()
        doc.nodes[doc.nodeIndex(a)!].isCollapsed = true
        #expect(doc.isNodeVisible(root))
        #expect(doc.isNodeVisible(a))
        #expect(!doc.isNodeVisible(c))
        #expect(doc.visibleNodeIDs == [root, a, b])
    }

    @Test func removingReparentsChildren() {
        var (doc, root, a, _, c) = Fixtures.smallTree()
        doc.removeNodes([a])
        #expect(doc.node(a) == nil)
        #expect(doc.node(c)?.parentID == root)
    }

    @Test func removingAChainReparentsToTheNearestSurvivor() {
        var (doc, root, a, _, c) = Fixtures.smallTree()
        let d = BrowserNode(parentID: c, frame: .zero)
        doc.nodes.append(d)
        doc.removeNodes([a, c])
        #expect(doc.node(d.id)?.parentID == root)
    }

    @Test func reparentingMovesSubtrees() {
        var (doc, root, a, b, c) = Fixtures.smallTree()
        do { let ok = doc.reparent(a, to: b); #expect(ok) }
        #expect(doc.ancestors(of: c) == [a, b, root])
        do { let ok = doc.reparent(a, to: nil); #expect(ok) }
        #expect(doc.node(a)?.parentID == nil)
        #expect(Set(doc.children(of: nil).map(\.id)) == [root, a])
    }

    @Test func reparentingRefusesCycles() {
        var (doc, root, a, _, c) = Fixtures.smallTree()
        #expect(!doc.canReparent(root, to: c))
        do { let ok = doc.reparent(a, to: c); #expect(!ok) }
        do { let ok = doc.reparent(a, to: a); #expect(!ok) }
        do { let ok = doc.reparent(a, to: UUID()); #expect(!ok) }
        #expect(doc.node(a)?.parentID == root)
    }

    @Test func survivesParentCyclesInDamagedFiles() {
        var x = BrowserNode(frame: .zero)
        var y = BrowserNode(frame: .zero)
        x.parentID = y.id
        y.parentID = x.id
        let doc = CanvasDocument(nodes: [x, y])
        // No infinite loops, and the tabs stay visible.
        #expect(doc.visibleNodeIDs == [x.id, y.id])
        #expect(doc.ancestors(of: x.id).count <= 2)
        #expect(doc.descendants(of: x.id).count <= 2)
        // Sanitizing breaks the cycle.
        let clean = doc.sanitized()
        #expect(clean.index.rootIDs.count >= 1)
        #expect(clean.index.rootByID.count == 2)
    }

    @Test func selfParentIsARoot() {
        var x = BrowserNode(frame: .zero)
        x.parentID = x.id
        let index = TreeIndex([x])
        #expect(index.rootIDs == [x.id])
        #expect(index.parent(of: x.id) == nil)
    }

    @Test func danglingParentIsARoot() {
        let x = BrowserNode(parentID: UUID(), frame: .zero)
        let doc = CanvasDocument(nodes: [x])
        #expect(doc.children(of: nil).map(\.id) == [x.id])
        #expect(doc.isNodeVisible(x.id))
    }

    @Test func duplicateIDsDoNotCrash() {
        let x = BrowserNode(frame: .zero)
        let doc = CanvasDocument(nodes: [x, x])
        #expect(doc.index.rootIDs == [x.id])
        #expect(doc.sanitized().nodes.count == 1)
    }

    @Test func freeFrameAvoidsObstacles() {
        let obstacle = CGRect(x: 0, y: 0, width: 100, height: 100)
        let preferred = CGRect(x: 50, y: 50, width: 100, height: 100)
        for direction in LayoutDirection.allCases {
            let frame = Placement.freeFrame(near: preferred, obstacles: [obstacle], spacing: 20, direction: direction)
            #expect(!frame.insetBy(dx: -9, dy: -9).intersects(obstacle), "\(direction)")
        }
        let nearest = Placement.nearestFreeFrame(near: CGRect(x: 0, y: 80, width: 100, height: 100),
                                                 obstacles: [obstacle], spacing: 20, vertical: true)
        #expect(nearest.minY == 120)
    }
}

@Suite struct ClosedTabsTests {
    @Test func reopeningRestoresTabsAndTheirPlaceInTheTree() {
        var (doc, root, a, _, c) = Fixtures.smallTree()
        let original = doc
        doc.close([a], remember: 10)
        #expect(doc.node(a) == nil)
        #expect(doc.node(c)?.parentID == root)
        let reopened = doc.reopenLastClosed()
        #expect(reopened == [a])
        #expect(doc.node(a) == original.node(a))
        #expect(doc.node(c)?.parentID == a)
        #expect(doc.closedTabs.isEmpty)
    }

    @Test func reopeningASubtreeKeepsItsShape() {
        var (doc, root, a, _, c) = Fixtures.smallTree()
        doc.close([a, c], remember: 10)
        let reopened = doc.reopenLastClosed()
        #expect(reopened.first == a)
        #expect(doc.node(c)?.parentID == a)
        #expect(doc.node(a)?.parentID == root)
    }

    @Test func reopeningAfterTheParentClosedMakesARoot() {
        var (doc, root, a, _, _) = Fixtures.smallTree()
        doc.close([a], remember: 10)
        doc.close([root], remember: 10)
        _ = doc.reopenLastClosed() // root
        doc.close([root], remember: 10)
        doc.closedTabs.removeLast()
        _ = doc.reopenLastClosed() // a, whose parent is gone
        #expect(doc.node(a)?.parentID == nil)
    }

    @Test func historyIsCapped() {
        var doc = CanvasDocument(nodes: (0 ..< 10).map { _ in BrowserNode(frame: .zero) })
        for node in doc.nodes { doc.close([node.id], remember: 3) }
        #expect(doc.closedTabs.count == 3)
        var none = CanvasDocument(nodes: [BrowserNode(frame: .zero)])
        none.close([none.nodes[0].id], remember: 0)
        #expect(none.closedTabs.isEmpty && none.nodes.isEmpty)
    }

    @Test func emptyHistoryReopensNothing() {
        var doc = CanvasDocument()
        #expect(doc.reopenLastClosed().isEmpty)
    }
}
