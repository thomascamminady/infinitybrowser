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

extension SyntheticCanvas {
    /// The canvas used for the README screenshots: a reading trail through Wikipedia articles
    /// about trees, with a group, a label, colors and a few drawings. Write it with
    /// `swift run CanvasBench --demo <folder>` and open it with `INFINITYBROWSER_DATA_DIR=<folder>`.
    public static func demo() -> CanvasDocument {
        let size = CGSize(width: 900, height: 620)
        var order: CGFloat = 0
        func wiki(_ article: String, _ title: String, parent: UUID?, color: String? = nil, label: String? = nil) -> BrowserNode {
            // Staggered start positions fix the order of siblings in the layout.
            order += 10
            return BrowserNode(parentID: parent, frame: CGRect(origin: CGPoint(x: order, y: order), size: size),
                               url: "https://en.wikipedia.org/wiki/\(article)", title: "\(title) - Wikipedia",
                               color: color, label: label)
        }
        let root = wiki("Tree_(graph_theory)", "Tree (graph theory)", parent: nil, color: "#4263EB", label: "Start")
        let graph = wiki("Graph_theory", "Graph theory", parent: root.id)
        let binary = wiki("Binary_tree", "Binary tree", parent: root.id)
        let spanning = wiki("Spanning_tree", "Spanning tree", parent: root.id)
        let search = wiki("Binary_search_tree", "Binary search tree", parent: binary.id)
        let kruskal = wiki("Kruskal%27s_algorithm", "Kruskal's algorithm", parent: spanning.id)
        let prim = wiki("Prim%27s_algorithm", "Prim's algorithm", parent: spanning.id)
        let disjoint = wiki("Disjoint-set_data_structure", "Disjoint-set data structure", parent: kruskal.id)
        var doc = CanvasDocument(nodes: [root, graph, binary, spanning, search, kruskal, prim, disjoint])
        // Extra room between siblings for the group's title pill when zoomed out.
        for (id, frame) in TreeLayout(siblingGap: 340).layout(doc) {
            if let i = doc.nodeIndex(id) { doc.nodes[i].frame = frame }
        }
        let start = doc.nodes[0].frame
        let orange = "#E8590C", green = "#2F9E44"
        doc.annotations = [
            Annotation(kind: .text, rect: CGRect(x: start.minX - 60, y: start.minY - 620, width: 1000, height: 110),
                       text: "Every link opens a branch", style: AnnotationStyle(strokeColor: orange, fontSize: 80), seed: 7),
            Annotation(kind: .arrow, points: [CGPoint(x: start.minX + 380, y: start.minY - 480),
                                               CGPoint(x: start.minX + 300, y: start.minY - 330),
                                               CGPoint(x: start.minX + 360, y: start.minY - 170)],
                       style: AnnotationStyle(strokeColor: orange, strokeWidth: 8), seed: 11),
        ]
        if let s = doc.node(spanning.id)?.frame {
            doc.annotations.append(Annotation(kind: .ellipse, rect: CGRect(x: s.minX + 60, y: s.maxY + 200, width: 680, height: 300),
                                              text: "compare these two", style: AnnotationStyle(strokeColor: green, strokeWidth: 6, fontSize: 60),
                                              seed: 5))
            doc.groups = [TabGroup(title: "Minimum spanning trees", color: green, members: [kruskal.id, prim.id])]
        }
        return doc
    }
}
