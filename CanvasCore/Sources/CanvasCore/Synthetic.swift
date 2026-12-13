import CoreGraphics
import Foundation

/// Deterministic synthetic canvases for benchmarks and stress tests.
public enum SyntheticCanvas {
    /// A forest of `count` tabs in `trees` trees, laid out as a tidy tree, with `drawings` freehand strokes.
    public static func make(count: Int, trees: Int = 8, drawings: Int = 0, seed: UInt64 = 1,
                            url: String = "about:blank") -> CanvasDocument {
        var rng = SeededRandom(seed: seed)
        var nodes: [BrowserNode] = []
        nodes.reserveCapacity(count)
        for i in 0 ..< count {
            let parent: UUID? = i < max(trees, 1) ? nil : nodes[Int(rng.next() % UInt64(nodes.count))].id
            let frame = CGRect(x: CGFloat(rng.next() % 40000), y: CGFloat(rng.next() % 40000), width: 1024, height: 720)
            nodes.append(BrowserNode(parentID: parent, frame: frame, url: url, title: "Tab \(i + 1)"))
        }
        var doc = CanvasDocument(nodes: nodes)
        for (id, frame) in TreeLayout().layout(doc) {
            if let i = doc.nodeIndex(id) { doc.nodes[i].frame = frame }
        }
        let bounds = doc.nodes.map(\.frame).unionRect ?? .zero
        for _ in 0 ..< drawings {
            let start = CGPoint(x: bounds.minX + CGFloat(rng.next() % UInt64(max(bounds.width, 1))),
                                y: bounds.minY + CGFloat(rng.next() % UInt64(max(bounds.height, 1))))
            var point = start
            var points: [CGPoint] = []
            for _ in 0 ..< 60 {
                point = point + CGPoint(x: rng.signedUnit() * 30, y: rng.signedUnit() * 30)
                points.append(point)
            }
            doc.annotations.append(Annotation(kind: .freehand, points: points, seed: rng.next(), scale: 4))
        }
        return doc
    }
}
