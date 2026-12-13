import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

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
