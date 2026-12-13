import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct ExcalidrawTests {
    /// A small scene in the shape excalidraw.com writes.
    static let sample = """
    {
      "type": "excalidraw", "version": 2, "source": "https://excalidraw.com",
      "elements": [
        {"id": "f1", "type": "frame", "x": -50, "y": -50, "width": 600, "height": 400, "name": "Ideas"},
        {"id": "r1", "type": "rectangle", "x": 0, "y": 0, "width": 200, "height": 100, "strokeColor": "#1e1e1e",
         "backgroundColor": "#ffc9c9", "fillStyle": "cross-hatch", "strokeWidth": 4, "strokeStyle": "dashed",
         "roughness": 2, "opacity": 50, "seed": 42, "frameId": "f1", "boundElements": [{"type": "text", "id": "t1"}]},
        {"id": "t1", "type": "text", "x": 50, "y": 40, "width": 100, "height": 25, "text": "Hello", "originalText": "Hello",
         "fontSize": 20, "fontFamily": 1, "containerId": "r1", "frameId": "f1"},
        {"id": "a1", "type": "arrow", "x": 300, "y": 50, "width": 100, "height": 0, "points": [[0, 0], [100, 0]],
         "startArrowhead": null, "endArrowhead": "arrow", "strokeColor": "#e03131", "frameId": "f1"},
        {"id": "l1", "type": "arrow", "x": 0, "y": 200, "width": 50, "height": 0, "points": [[0, 0], [50, 0]],
         "startArrowhead": null, "endArrowhead": null},
        {"id": "d1", "type": "freedraw", "x": 10, "y": 300, "width": 20, "height": 20, "points": [[0, 0], [10, 10], [20, 5]]},
        {"id": "x1", "type": "text", "x": 500, "y": 500, "width": 80, "height": 25, "text": "note", "fontSize": 16, "fontFamily": 3},
        {"id": "i1", "type": "image", "x": 0, "y": 0, "width": 10, "height": 10, "fileId": "abc"},
        {"id": "e1", "type": "embeddable", "x": 800, "y": 0, "width": 640, "height": 360, "link": "https://example.com"},
        {"id": "gone", "type": "rectangle", "x": 0, "y": 0, "width": 1, "height": 1, "isDeleted": true}
      ],
      "appState": {}, "files": {}
    }
    """

    @Test func importsShapesTextArrowsFramesAndEmbeds() throws {
        let scene = try Excalidraw.parse(Data(Self.sample.utf8))
        #expect(scene.skipped == 1) // the image
        #expect(scene.nodes.count == 1)
        #expect(scene.nodes[0].url == "https://example.com")
        #expect(scene.nodes[0].frame == CGRect(x: 800, y: 0, width: 640, height: 360))

        let kinds = scene.annotations.map(\.kind)
        #expect(kinds == [.rectangle, .arrow, .line, .freehand, .text])
        let rect = scene.annotations[0]
        #expect(rect.text == "Hello")
        #expect(rect.style.strokeColor == "ink")
        #expect(rect.style.fillColor == "#ffc9c9")
        #expect(rect.style.fillStyle == .crossHatch)
        #expect(rect.style.dash == .dashed)
        #expect(rect.style.sloppiness == 2)
        #expect(rect.style.opacity == 0.5)
        #expect(rect.seed == 42)
        #expect(scene.annotations[1].points == [CGPoint(x: 300, y: 50), CGPoint(x: 400, y: 50)])
        #expect(scene.annotations[1].style.strokeColor == "#e03131")
        #expect(scene.annotations[3].points.last == CGPoint(x: 30, y: 305))
        #expect(scene.annotations[4].style.fontFamily == .code)

        #expect(scene.groups.count == 1)
        #expect(scene.groups[0].title == "Ideas")
        #expect(scene.groups[0].members == [scene.annotations[0].id, scene.annotations[1].id])
    }

    @Test func rejectsOtherJSON() {
        #expect(throws: Excalidraw.ImportError.self) { try Excalidraw.parse(Data(#"{"type":"other","elements":[]}"#.utf8)) }
        #expect(Excalidraw.looksLikeScene(Self.sample))
        #expect(!Excalidraw.looksLikeScene("hello excalidraw"))
    }

    @Test func tabsTreesDrawingsAndGroupsSurviveARoundTrip() throws {
        let root = BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300), url: "https://a.example", title: "A",
                               color: "#E5484D", label: "Start")
        let child = BrowserNode(parentID: root.id, frame: CGRect(x: 600, y: 0, width: 400, height: 300), url: "https://b.example", title: "B")
        var shape = Annotation(kind: .ellipse, rect: CGRect(x: 0, y: 500, width: 100, height: 60), text: "Idea",
                               style: AnnotationStyle(strokeColor: "#1971c2", fillColor: "#a5d8ff", fillStyle: .solid, sloppiness: 0))
        shape.seed = 99
        let arrow = Annotation(kind: .arrow, points: [CGPoint(x: 0, y: 700), CGPoint(x: 50, y: 720), CGPoint(x: 100, y: 700)])
        let note = Annotation(kind: .text, rect: CGRect(x: 300, y: 600, width: 120, height: 40), text: "two\nlines")
        let group = TabGroup(title: "Trip", members: [root.id, child.id])

        for clipboard in [false, true] {
            let data = try Excalidraw.export(nodes: [root, child], annotations: [shape, arrow, note], groups: [group],
                                             treeColors: [root.id: "#E5484D", child.id: "#E5484D"], clipboard: clipboard)
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(json["type"] as? String == (clipboard ? "excalidraw/clipboard" : "excalidraw"))
            #expect((json["version"] as? Int) == (clipboard ? nil : 2))
            let scene = try Excalidraw.parse(data)

            #expect(scene.nodes.count == 2)
            let a = try #require(scene.nodes.first { $0.url == "https://a.example" })
            let b = try #require(scene.nodes.first { $0.url == "https://b.example" })
            #expect(b.parentID == a.id)
            #expect(a.label == "Start")
            #expect(a.color == "#E5484D")
            #expect(a.frame == root.frame)

            #expect(scene.annotations.map(\.kind) == [.ellipse, .arrow, .text])
            #expect(scene.annotations[0].text == "Idea")
            #expect(scene.annotations[0].style.fillColor == "#a5d8ff")
            #expect(scene.annotations[0].style.sloppiness == 0)
            #expect(scene.annotations[0].seed == 99)
            #expect(scene.annotations[1].points == arrow.points)
            #expect(scene.annotations[2].text == "two\nlines")

            #expect(scene.groups.map(\.title) == ["Trip"])
            #expect(Set(scene.groups[0].members) == [a.id, b.id])
        }
    }
}
