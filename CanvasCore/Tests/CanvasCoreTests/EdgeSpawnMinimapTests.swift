import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct EdgeTests {
    let parent = CGRect(x: 0, y: 0, width: 100, height: 80)

    @Test(arguments: [
        (CGRect(x: 300, y: 0, width: 100, height: 80), Side.right, Side.left),
        (CGRect(x: -300, y: 0, width: 100, height: 80), Side.left, Side.right),
        (CGRect(x: 0, y: 300, width: 100, height: 80), Side.bottom, Side.top),
        (CGRect(x: 0, y: -300, width: 100, height: 80), Side.top, Side.bottom),
        (CGRect(x: 300, y: 150, width: 100, height: 80), Side.right, Side.left),
    ])
    func connectsFacingSides(child: CGRect, start: Side, end: Side) {
        let sides = EdgeRouter.sides(from: parent, to: child)
        #expect(sides.start == start && sides.end == end)
    }

    @Test(arguments: EdgeStyle.allCases)
    func routesStartAndEndOnTheTabs(style: EdgeStyle) {
        let child = CGRect(x: 400, y: 300, width: 100, height: 80)
        let route = EdgeRouter.route(from: parent, to: child, style: style)
        #expect(route.start == CGPoint(x: 100, y: 40))
        #expect(route.end == CGPoint(x: 400, y: 340))
        #expect(route.elements.last?.endPoint == route.end)
        #expect(route.endDirection == CGPoint(x: 1, y: 0))
        let points = route.flattened()
        #expect(points.first == route.start && points.last == route.end)
        // The edge stays between the tabs.
        let corridor = CGRect(x: 100, y: 40, width: 300, height: 300).insetBy(dx: -1, dy: -1)
        #expect(points.allSatisfy { corridor.contains($0) })
        #expect(route.distance(to: route.midpoint) < 1)
    }

    @Test func elbowsAreOrthogonal() {
        let child = CGRect(x: 400, y: 300, width: 100, height: 80)
        let route = EdgeRouter.route(from: parent, to: child, style: .elbow, cornerRadius: 0)
        let points = route.flattened()
        for (a, b) in zip(points, points.dropFirst()) {
            #expect(a.x == b.x || a.y == b.y)
        }
    }

    @Test func treeColorsAreStable() {
        let id = UUID()
        let palette = ["#111111", "#222222", "#333333"]
        let first = TreeColoring.paletteIndex(for: id, count: 3)
        #expect((0 ..< 10).allSatisfy { _ in TreeColoring.paletteIndex(for: id, count: 3) == first })
        var (doc, root, _, _, c) = Fixtures.smallTree()
        var colors = TreeColoring.colors(for: doc.index, palette: palette)
        #expect(colors[c] == colors[root])
        doc.nodes[doc.nodeIndex(root)!].color = "#ABCDEF"
        colors = TreeColoring.colors(for: doc.index, palette: palette)
        #expect(colors[c] == "#ABCDEF")
    }

    @Test func colorsSpreadAcrossThePalette() {
        let counts = (0 ..< 400).reduce(into: [Int: Int]()) { counts, _ in
            counts[TreeColoring.paletteIndex(for: UUID(), count: 8), default: 0] += 1
        }
        #expect(counts.count == 8)
        #expect(counts.values.allSatisfy { $0 > 20 })
    }
}

@Suite struct SpawnTests {
    func planner(_ placement: SpawnPlacement = .nextToSiblings, direction: LayoutDirection = .right) -> SpawnPlanner {
        var spawn = AppConfig.Spawn()
        spawn.placement = placement
        var layout = AppConfig.Layout()
        layout.direction = direction
        layout.siblingGap = 40
        layout.levelGap = 100
        return SpawnPlanner(spawn: spawn, layout: layout)
    }

    @Test func firstChildGoesBesideTheParent() {
        let parent = BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let doc = CanvasDocument(nodes: [parent])
        let frame = planner().frame(forChildOf: parent.id, size: CGSize(width: 400, height: 300), in: doc)
        #expect(frame == CGRect(x: 500, y: 0, width: 400, height: 300))
    }

    @Test(arguments: LayoutDirection.allCases)
    func childrenFollowTheLayoutDirection(direction: LayoutDirection) {
        let parent = BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        var doc = CanvasDocument(nodes: [parent])
        let p = planner(direction: direction)
        for _ in 0 ..< 4 {
            let frame = p.frame(forChildOf: parent.id, size: parent.frame.size, in: doc)
            switch direction {
            case .right: #expect(frame.minX == parent.frame.maxX + 100)
            case .left: #expect(frame.maxX == parent.frame.minX - 100)
            case .down: #expect(frame.minY == parent.frame.maxY + 100)
            case .up: #expect(frame.maxY == parent.frame.minY - 100)
            }
            doc.nodes.append(BrowserNode(parentID: parent.id, frame: frame))
        }
        #expect(Fixtures.overlaps(in: doc).isEmpty)
    }

    @Test func nextChildStacksBelowSiblings() {
        let parent = BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let sibling = BrowserNode(parentID: parent.id, frame: CGRect(x: 520, y: 50, width: 400, height: 300))
        let doc = CanvasDocument(nodes: [parent, sibling])
        let frame = planner().frame(forChildOf: parent.id, size: CGSize(width: 400, height: 300), in: doc)
        #expect(frame.minX == 520)
        #expect(frame.minY == 390)
    }

    @Test func nearParentTakesTheClosestFreeSpot() {
        let parent = BrowserNode(frame: CGRect(x: 0, y: 1000, width: 400, height: 300))
        let blocker = BrowserNode(frame: CGRect(x: 500, y: 1000, width: 400, height: 250))
        let above = BrowserNode(frame: CGRect(x: 500, y: 500, width: 400, height: 100))
        let doc = CanvasDocument(nodes: [parent, blocker, above])
        let frame = planner(.nearParent).frame(forChildOf: parent.id, size: CGSize(width: 400, height: 300), in: doc)
        #expect(Fixtures.overlaps(in: CanvasDocument(nodes: doc.nodes + [BrowserNode(frame: frame)])).isEmpty)
        #expect(frame.minX == 500)
        #expect(abs(frame.minY - 1000) <= 340)
    }

    @Test func spawnIntoACrowdedCanvasNeverOverlaps() {
        var doc = Fixtures.randomForest(seed: 3, count: 30)
        doc = Fixtures.applying(TreeLayout().layout(doc), to: doc)
        let p = planner()
        for (i, node) in doc.nodes.prefix(10).enumerated() {
            let frame = p.frame(forChildOf: node.id, size: CGSize(width: 500 + CGFloat(i) * 10, height: 400), in: doc)
            doc.nodes.append(BrowserNode(parentID: node.id, frame: frame))
            #expect(Fixtures.overlaps(in: doc).isEmpty, "child \(i)")
        }
    }

    @Test func childSizeFollowsSettings() {
        var p = planner()
        let parent = CGRect(x: 0, y: 0, width: 333, height: 222)
        #expect(p.childSize(parent: parent, defaultSize: CGSize(width: 10, height: 10)) == parent.size)
        p.spawn.childSize = .default
        #expect(p.childSize(parent: parent, defaultSize: CGSize(width: 10, height: 10)) == CGSize(width: 10, height: 10))
    }

    @Test func spawnAnimationStartsAtTheParentsExit() {
        let parent = CGRect(x: 0, y: 0, width: 400, height: 300)
        let child = CGRect(x: 500, y: 0, width: 400, height: 300)
        let start = planner().origin(forChildFrame: child, parent: parent)
        #expect(start.center == CGPoint(x: 400, y: 150))
    }
}

@Suite struct MinimapTests {
    @Test func projectsContentInsideTheMinimap() {
        let content = CGRect(x: -5000, y: 2000, width: 10000, height: 3000)
        let viewport = CGRect(x: 0, y: 0, width: 1400, height: 900)
        let size = CGSize(width: 220, height: 150)
        let projection = MinimapProjection(content: content, viewport: viewport, size: size, padding: 8)
        let frame = CGRect(origin: .zero, size: size).insetBy(dx: 7.99, dy: 7.99)
        #expect(frame.contains(projection.toMinimap(content)))
        #expect(frame.contains(projection.toMinimap(viewport)))
    }

    @Test func roundTripsPoints() {
        let projection = MinimapProjection(content: CGRect(x: 10, y: 10, width: 500, height: 900),
                                           viewport: CGRect(x: 0, y: 0, width: 100, height: 100),
                                           size: CGSize(width: 200, height: 120))
        let world = CGPoint(x: 123, y: 456)
        let back = projection.toWorld(projection.toMinimap(world))
        #expect(abs(back.x - world.x) < 1e-9 && abs(back.y - world.y) < 1e-9)
    }

    @Test func emptyCanvasShowsTheViewport() {
        let viewport = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let projection = MinimapProjection(content: .null, viewport: viewport, size: CGSize(width: 200, height: 120), padding: 0)
        #expect(abs(projection.scale - 0.2) < 1e-9)
    }

    @Test func clickingCentersTheCamera() {
        let projection = MinimapProjection(content: CGRect(x: 0, y: 0, width: 2000, height: 1000),
                                           viewport: CGRect(x: 0, y: 0, width: 100, height: 100),
                                           size: CGSize(width: 200, height: 100), padding: 0)
        let camera = projection.camera(centeredAt: CGPoint(x: 100, y: 50), zoom: 0.5, viewSize: CGSize(width: 800, height: 600))
        let center = camera.worldCenter(viewSize: CGSize(width: 800, height: 600))
        #expect(abs(center.x - 1000) < 1e-9 && abs(center.y - 500) < 1e-9)
    }
}
