import CanvasCore
import Foundation
import Testing

@Suite struct LibraryTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func theMainCanvasOpensWhenNothingElseWasOpen() {
        #expect(CanvasLibrary().openAtLaunch == [CanvasLibrary.mainID])
        var library = CanvasLibrary()
        library.opened("main", now: t0)
        library.opened("b", now: t0 + 1)
        #expect(library.openAtLaunch == ["main", "b"])
    }

    @Test func closingAWindowKeepsItsCanvasForLater() {
        var library = CanvasLibrary()
        library.opened("main", now: t0)
        library.opened("b", now: t0 + 1)
        let deleted = library.closed("b", name: "Graphs", tabCount: 3, isBlank: false, othersOpen: true, now: t0 + 2)
        #expect(!deleted)
        #expect(library.openAtLaunch == ["main"])
        #expect(library.recentlyClosed.map(\.id) == ["b"])
        #expect(library.recentlyClosed.first?.menuTitle == "Graphs — 3 tabs")

        library.opened("b", now: t0 + 3)
        #expect(library.recentlyClosed.isEmpty)
        #expect(library.openAtLaunch == ["main", "b"])
    }

    @Test func aBlankCanvasIsForgottenButMainNeverIs() {
        var library = CanvasLibrary()
        library.opened("main", now: t0)
        library.opened("b", now: t0)
        let deleteB = library.closed("b", name: "Empty Canvas", tabCount: 1, isBlank: true, othersOpen: true)
        #expect(deleteB)
        #expect(library.entry("b") == nil)
        let deleteMain = library.closed("main", name: "Empty Canvas", tabCount: 0, isBlank: true, othersOpen: true)
        #expect(!deleteMain)
        #expect(library.entry("main") != nil)
    }

    @Test func theLastWindowComesBackAtLaunch() {
        var library = CanvasLibrary()
        library.opened("main", now: t0)
        library.opened("b", now: t0)
        library.closed("main", name: "A", tabCount: 2, isBlank: false, othersOpen: true, now: t0 + 1)
        library.closed("b", name: "B", tabCount: 2, isBlank: false, othersOpen: false, now: t0 + 2)
        #expect(library.openAtLaunch == ["b"])
        #expect(library.recentlyClosed.map(\.id) == ["main"])
    }

    @Test func recentlyClosedIsNewestFirst() {
        var library = CanvasLibrary()
        for (i, id) in ["main", "a", "b", "c"].enumerated() { library.opened(id, now: t0 + Double(i)) }
        library.closed("b", name: "B", tabCount: 1, isBlank: false, othersOpen: true, now: t0 + 10)
        library.closed("a", name: "A", tabCount: 1, isBlank: false, othersOpen: true, now: t0 + 11)
        #expect(library.recentlyClosed.map(\.id) == ["a", "b"])
    }

    @Test func itSurvivesAWriteAndRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var library = CanvasLibrary()
        library.opened("main", now: t0)
        library.closed("main", name: "Trees", tabCount: 8, isBlank: false, othersOpen: true, now: t0)
        try library.encoded().write(to: CanvasLibrary.fileURL(in: folder))
        #expect(CanvasLibrary.load(from: folder) == library)
        #expect(CanvasLibrary.directory(for: "main", in: folder) == folder)
        #expect(CanvasLibrary.directory(for: "x", in: folder).path.hasSuffix("Canvases/x"))
    }

    @Test func aCanvasIsNamedAfterItsFirstTree() {
        var doc = CanvasDocument()
        #expect(doc.name == "Empty Canvas")
        #expect(doc.isBlank)
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let older = BrowserNode(frame: frame, url: "https://a.example", title: "Older", createdAt: t0)
        let newer = BrowserNode(frame: frame, url: "https://b.example", title: "Newer", createdAt: t0 + 5)
        let child = BrowserNode(parentID: newer.id, frame: frame, url: "https://c.example", title: "Child", createdAt: t0 - 5)
        doc.nodes = [newer, child, older]
        #expect(doc.name == "Older", "the oldest tree, not the first in the list or a child")
        doc.nodes[2].label = "Research"
        #expect(doc.name == "Research")
        #expect(!doc.isBlank)

        doc.nodes = [BrowserNode(frame: frame), BrowserNode(frame: frame, url: "about:blank")]
        #expect(doc.isBlank)
        doc.annotations = [Annotation(kind: .text, rect: frame, text: "note")]
        #expect(!doc.isBlank, "a drawing is worth keeping")
    }

    @Test func windowsComeBackWithTheirCanvasesInOrder() throws {
        var library = CanvasLibrary()
        for id in ["main", "b", "c", "d"] { library.opened(id, now: t0) }
        library.windows = [
            .init(id: "w1", canvases: ["c", "main"], selected: "main"),
            .init(id: "w2", canvases: ["b", "gone"], selected: "gone"),
        ]
        let launch = library.launchWindows
        #expect(launch.map(\.id) == ["w1", "w2"])
        #expect(launch.map(\.canvases) == [["c", "main", "d"], ["b"]], "an open canvas no window lists joins the first")
        #expect(launch[0].selected == "main")
        #expect(launch[1].selected == nil, "its canvas in front is gone")
        #expect(library.openAtLaunch == ["c", "main", "d", "b"])

        let decoded = try JSONDecoder.iso.decode(CanvasLibrary.self, from: library.encoded())
        #expect(decoded == library)
    }

    @Test func aLibraryFromBeforeWindowsHadTabsOpensEverythingInOneWindow() throws {
        let json = #"{ "canvases": [ { "id": "main", "name": "", "tabCount": 2, "isOpen": true, "lastUsed": "2026-01-01T00:00:00Z" },"#
            + #" { "id": "b", "name": "B", "tabCount": 1, "isOpen": true, "lastUsed": "2026-01-01T00:00:00Z" } ] }"#
        let library = try JSONDecoder.iso.decode(CanvasLibrary.self, from: Data(json.utf8))
        #expect(library.windows.isEmpty)
        #expect(library.launchWindows.map(\.canvases) == [["main", "b"]])
        #expect(CanvasLibrary().launchWindows.map(\.canvases) == [["main"]])
    }

    @Test func treesAreListedInTheOrderTheyWereStarted() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let t = Date(timeIntervalSince1970: 1_000)
        let late = BrowserNode(frame: frame, url: "https://late.example", createdAt: t + 20)
        let early = BrowserNode(frame: frame, url: "https://early.example", createdAt: t)
        let old = BrowserNode(frame: frame, url: "https://old.example")
        let child = BrowserNode(parentID: early.id, frame: frame, url: "https://child.example", createdAt: t + 1)
        let orphan = BrowserNode(parentID: UUID(), frame: frame, url: "https://orphan.example", createdAt: t + 10)
        let doc = CanvasDocument(nodes: [old, late, child, early, orphan])
        #expect(doc.rootsInOrder.map(\.url) == ["https://old.example", "https://early.example", "https://orphan.example", "https://late.example"],
                "a tab whose parent is gone starts a tree; tabs without a time are older than any with one")
    }

    /// A canvas from before tabs had a creation time keeps its name when a new tree is started.
    @Test func aNewTreeDoesNotRenameAnOldCanvas() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        var doc = CanvasDocument(nodes: [BrowserNode(frame: frame, url: "https://old.example", label: "Research")])
        #expect(doc.name == "Research")
        doc.nodes.append(BrowserNode(frame: frame, url: "https://new.example", title: "New", createdAt: Date()))
        #expect(doc.name == "Research")
    }

    @Test func aCanvasCanBeNamed() throws {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        var doc = CanvasDocument()
        doc.nodes = [BrowserNode(frame: frame, url: "https://a.example", title: "A Page")]
        #expect(doc.name == "A Page")
        doc.title = "Research"
        #expect(doc.name == "Research")
        doc.title = "   "
        #expect(doc.name == "A Page", "a blank name doesn't count")
        doc.title = "Research"
        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: JSONEncoder().encode(doc))
        #expect(decoded.title == "Research")
    }
}

private extension JSONDecoder {
    static var iso: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
