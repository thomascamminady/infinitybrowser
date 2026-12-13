import CoreGraphics
import Foundation
@testable import CanvasCore

/// Builders and checks shared by the tests.
enum Fixtures {
    static let size = CGSize(width: 100, height: 80)

    /// root → a → c, root → b
    static func smallTree() -> (CanvasDocument, root: UUID, a: UUID, b: UUID, c: UUID) {
        let root = BrowserNode(frame: CGRect(origin: .zero, size: size))
        let a = BrowserNode(parentID: root.id, frame: CGRect(origin: CGPoint(x: 500, y: 0), size: size))
        let b = BrowserNode(parentID: root.id, frame: CGRect(origin: CGPoint(x: 300, y: 900), size: size))
        let c = BrowserNode(parentID: a.id, frame: CGRect(origin: CGPoint(x: -400, y: 40), size: size))
        return (CanvasDocument(nodes: [root, a, b, c]), root.id, a.id, b.id, c.id)
    }

    /// A random forest with `count` tabs, deterministic for a given seed. Tabs are scattered
    /// randomly (overlapping), sizes vary when `varySizes` is set.
    static func randomForest(seed: UInt64, count: Int, trees: Int = 3, varySizes: Bool = true,
                             collapseSome: Bool = false) -> CanvasDocument {
        var rng = SeededRandom(seed: seed)
        var nodes: [BrowserNode] = []
        for i in 0 ..< count {
            let width: CGFloat = varySizes ? 320 + CGFloat(rng.next() % 900) : 1024
            let height: CGFloat = varySizes ? 220 + CGFloat(rng.next() % 700) : 720
            let origin = CGPoint(x: CGFloat(rng.next() % 20000) - 10000, y: CGFloat(rng.next() % 20000) - 10000)
            let parent: UUID? = i < trees || nodes.isEmpty ? nil : nodes[Int(rng.next() % UInt64(nodes.count))].id
            var node = BrowserNode(parentID: parent, frame: CGRect(origin: origin, size: CGSize(width: width, height: height)))
            if collapseSome, rng.next() % 9 == 0 { node.isCollapsed = true }
            nodes.append(node)
        }
        return CanvasDocument(nodes: nodes)
    }

    static func applying(_ frames: [UUID: CGRect], to document: CanvasDocument) -> CanvasDocument {
        var doc = document
        for i in doc.nodes.indices {
            if let frame = frames[doc.nodes[i].id] { doc.nodes[i].frame = frame }
        }
        return doc
    }

    /// Pairs of visible tabs that overlap (shrunk by `tolerance` so touching edges don't count).
    static func overlaps(in document: CanvasDocument, tolerance: CGFloat = 0.5) -> [(UUID, UUID)] {
        let visible = document.visibleNodeIDs
        let nodes = document.nodes.filter { visible.contains($0.id) }
        var result: [(UUID, UUID)] = []
        for i in nodes.indices {
            for j in nodes.indices where j > i {
                if nodes[i].frame.insetBy(dx: tolerance, dy: tolerance).intersects(nodes[j].frame.insetBy(dx: tolerance, dy: tolerance)) {
                    result.append((nodes[i].id, nodes[j].id))
                }
            }
        }
        return result
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CanvasCoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Measures the median wall-clock time of `body` over `iterations` runs, in milliseconds.
func medianMilliseconds(iterations: Int = 5, _ body: () -> Void) -> Double {
    var samples: [Double] = []
    for _ in 0 ..< iterations {
        let start = DispatchTime.now().uptimeNanoseconds
        body()
        samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    return samples.sorted()[samples.count / 2]
}
