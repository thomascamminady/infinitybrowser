import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct CameraTests {
    @Test func roundTripsBetweenWorldAndScreen() {
        let camera = Camera(origin: CGPoint(x: 100, y: -50), zoom: 0.5)
        let world = CGPoint(x: 340, y: 210)
        let back = camera.toWorld(camera.toScreen(world))
        #expect(abs(back.x - world.x) < 1e-9 && abs(back.y - world.y) < 1e-9)
    }

    @Test func zoomKeepsAnchorFixed() {
        var camera = Camera(origin: .zero, zoom: 1)
        let anchor = CGPoint(x: 200, y: 150)
        let before = camera.toWorld(anchor)
        camera.setZoom(2.5, anchor: anchor)
        let after = camera.toWorld(anchor)
        #expect(abs(before.x - after.x) < 1e-9 && abs(before.y - after.y) < 1e-9)
        #expect(camera.zoom == 2.5)
    }

    @Test func zoomIsClamped() {
        var camera = Camera()
        camera.setZoom(100, anchor: .zero)
        #expect(camera.zoom == Camera.maxZoom)
        camera.setZoom(0, anchor: .zero)
        #expect(camera.zoom == Camera.minZoom)
    }

    @Test func fittingCentersRect() {
        let rect = CGRect(x: 1000, y: 500, width: 400, height: 200)
        let viewSize = CGSize(width: 800, height: 600)
        let camera = Camera.fitting(rect, viewSize: viewSize, padding: 0, maxZoom: 10)
        #expect(camera.zoom == 2)
        let center = camera.toScreen(rect.center)
        #expect(abs(center.x - 400) < 1e-9 && abs(center.y - 300) < 1e-9)
    }

    @Test func interpolationHitsEndpoints() {
        let size = CGSize(width: 800, height: 600)
        let a = Camera(origin: .zero, zoom: 1)
        let b = Camera(origin: CGPoint(x: 500, y: 300), zoom: 0.25)
        #expect(a.interpolated(to: b, t: 0, viewSize: size).zoom == 1)
        let end = a.interpolated(to: b, t: 1, viewSize: size)
        #expect(abs(end.zoom - 0.25) < 1e-9)
        #expect(abs(end.origin.x - 500) < 1e-6 && abs(end.origin.y - 300) < 1e-6)
    }
}

@Suite struct TreeTests {
    func makeTree() -> (CanvasDocument, root: UUID, a: UUID, b: UUID, c: UUID) {
        let size = CGSize(width: 100, height: 80)
        let root = BrowserNode(frame: CGRect(origin: .zero, size: size))
        let a = BrowserNode(parentID: root.id, frame: CGRect(origin: CGPoint(x: 500, y: 0), size: size))
        let b = BrowserNode(parentID: root.id, frame: CGRect(origin: CGPoint(x: 300, y: 900), size: size))
        let c = BrowserNode(parentID: a.id, frame: CGRect(origin: CGPoint(x: -400, y: 40), size: size))
        return (CanvasDocument(nodes: [root, a, b, c]), root.id, a.id, b.id, c.id)
    }

    @Test func queriesRelationships() {
        let (doc, root, a, b, c) = makeTree()
        #expect(doc.children(of: root).map(\.id) == [a, b])
        #expect(Set(doc.descendants(of: root)) == [a, b, c])
        #expect(doc.ancestors(of: c) == [a, root])
        #expect(doc.children(of: nil).map(\.id) == [root])
    }

    @Test func collapsingHidesDescendants() {
        var (doc, root, a, _, c) = makeTree()
        doc.nodes[doc.nodeIndex(a)!].isCollapsed = true
        #expect(doc.isNodeVisible(root))
        #expect(doc.isNodeVisible(a))
        #expect(!doc.isNodeVisible(c))
    }

    @Test func removingReparentsChildren() {
        var (doc, root, a, _, c) = makeTree()
        doc.removeNodes([a])
        #expect(doc.node(a) == nil)
        #expect(doc.node(c)?.parentID == root)
    }

    @Test func layoutPlacesChildrenToTheRightWithoutOverlap() {
        let (doc, root, a, b, c) = makeTree()
        let layout = TreeLayout(horizontalGap: 50, verticalGap: 20, treeGap: 100)
        var frames = Dictionary(uniqueKeysWithValues: doc.nodes.map { ($0.id, $0.frame) })
        frames.merge(layout.layout(doc)) { $1 }
        #expect(frames[a]!.minX == frames[root]!.maxX + 50)
        #expect(frames[b]!.minX == frames[root]!.maxX + 50)
        #expect(frames[c]!.minX == frames[a]!.maxX + 50)
        #expect(frames[a]!.maxY + 20 <= frames[b]!.minY)
        // Root is vertically centered on its children.
        let childrenSpan = frames[a]!.minY ... frames[b]!.maxY
        #expect(abs(frames[root]!.midY - (childrenSpan.lowerBound + childrenSpan.upperBound) / 2) < 1e-9)
        // Layout is idempotent.
        var laidOut = doc
        for i in laidOut.nodes.indices { laidOut.nodes[i].frame = frames[laidOut.nodes[i].id]! }
        #expect(layout.layout(laidOut).isEmpty)
    }

    @Test func newChildGoesRightOfParent() {
        let parent = BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let doc = CanvasDocument(nodes: [parent])
        let frame = doc.frameForNewChild(of: parent.id, size: CGSize(width: 400, height: 300))
        #expect(frame.minX > parent.frame.maxX)
        #expect(!frame.intersects(parent.frame))
    }
}

@Suite struct URLInputTests {
    @Test(arguments: [
        ("https://apple.com", "https://apple.com"),
        ("apple.com", "https://apple.com"),
        ("en.wikipedia.org/wiki/Tree", "https://en.wikipedia.org/wiki/Tree"),
        ("localhost:3000", "http://localhost:3000"),
        ("192.168.1.10:8080/x", "http://192.168.1.10:8080/x"),
        ("about:blank", "about:blank"),
    ])
    func recognisesAddresses(input: String, expected: String) {
        #expect(URLInput.url(from: input)?.absoluteString == expected)
    }

    @Test(arguments: ["infinite canvas browser", "1.5", "swift", "what is apple.com"])
    func searchesEverythingElse(input: String) {
        let url = URLInput.url(from: input)
        #expect(url?.host() == "duckduckgo.com")
    }

    @Test func emptyInputIsNil() {
        #expect(URLInput.url(from: "   ") == nil)
    }
}

@Suite struct SketchTests {
    @Test func sameSeedSameDrawing() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let a = Sketch.rectangle(rect, roughness: 1, seed: 42)
        let b = Sketch.rectangle(rect, roughness: 1, seed: 42)
        let c = Sketch.rectangle(rect, roughness: 1, seed: 43)
        #expect(a == b)
        #expect(a != c)
    }

    @Test func roughShapesStayCloseToTheirBounds() {
        let rect = CGRect(x: 10, y: 10, width: 300, height: 200)
        for seed in UInt64(1) ... 20 {
            let box = Sketch.ellipse(rect, roughness: 2, seed: seed).boundingBoxOfPath
            #expect(rect.insetBy(dx: -20, dy: -20).contains(box))
        }
    }

    @Test func precisePathsAreExact() {
        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        #expect(Sketch.diamond(rect, roughness: 0, seed: 1).boundingBoxOfPath == rect)
    }

    @Test func simplifyKeepsEndpoints() {
        let points = (0 ... 50).map { CGPoint(x: CGFloat($0), y: sin(CGFloat($0) / 50) * 0.1) }
        let simple = simplify(points, epsilon: 0.5)
        #expect(simple.first == points.first && simple.last == points.last)
        #expect(simple.count == 2)
    }
}

@Suite struct ArrangeTests {
    let a = UUID(), b = UUID(), c = UUID()

    @Test func alignsLeft() {
        let rects = [a: CGRect(x: 10, y: 0, width: 50, height: 50), b: CGRect(x: 40, y: 100, width: 20, height: 20)]
        let deltas = Arrange.align(rects, to: .left)
        #expect(deltas[a] == nil)
        #expect(deltas[b] == CGPoint(x: -30, y: 0))
    }

    @Test func distributesEvenly() {
        let rects = [
            a: CGRect(x: 0, y: 0, width: 10, height: 10),
            b: CGRect(x: 15, y: 0, width: 10, height: 10),
            c: CGRect(x: 100, y: 0, width: 10, height: 10),
        ]
        let deltas = Arrange.distribute(rects, axis: .horizontal)
        #expect(deltas[b] == CGPoint(x: 35, y: 0))
        #expect(deltas[a] == nil && deltas[c] == nil)
    }

    @Test func snapsToNearbyEdges() {
        let moving = CGRect(x: 103, y: 500, width: 50, height: 50)
        let other = CGRect(x: 100, y: 0, width: 80, height: 80)
        let result = Snapping.snap(moving, to: [other], threshold: 5)
        #expect(result.offset == CGPoint(x: -3, y: 0))
        #expect(result.guides.contains { $0.orientation == .vertical && $0.position == 100 })
    }

    @Test func hitTestsAnnotations() {
        let line = Annotation(kind: .arrow, points: [.zero, CGPoint(x: 100, y: 0)])
        #expect(line.hitTest(CGPoint(x: 50, y: 3), tolerance: 4))
        #expect(!line.hitTest(CGPoint(x: 50, y: 30), tolerance: 4))
        let box = Annotation(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(box.hitTest(CGPoint(x: 0, y: 50), tolerance: 4))
        #expect(!box.hitTest(CGPoint(x: 50, y: 50), tolerance: 4))
    }
}

@Suite struct PersistenceTests {
    @Test func documentRoundTripsThroughJSON() throws {
        var doc = CanvasDocument()
        doc.nodes.append(BrowserNode(frame: CGRect(x: 1, y: 2, width: 3, height: 4), url: "https://example.com", title: "Example"))
        doc.annotations.append(Annotation(kind: .text, rect: CGRect(x: 0, y: 0, width: 10, height: 10), text: "hi"))
        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: data)
        #expect(decoded == doc)
    }
}
