import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct AttachmentTests {
    private func tab(_ x: CGFloat, _ y: CGFloat = 0, parent: UUID? = nil, isPrivate: Bool = false) -> BrowserNode {
        BrowserNode(parentID: parent, frame: CGRect(x: x, y: y, width: 800, height: 600), url: "https://example.com/\(x)", isPrivate: isPrivate)
    }

    private func box(_ rect: CGRect) -> Annotation { Annotation(kind: .rectangle, rect: rect) }
    private func arrow(_ a: CGPoint, _ b: CGPoint) -> Annotation { Annotation(kind: .arrow, points: [a, b]) }

    @Test func aDrawingOnOrBesideATabBelongsToIt() {
        let left = tab(0), right = tab(1200)
        let doc = CanvasDocument(nodes: [left, right])
        #expect(doc.tabsForDrawing(box(CGRect(x: 100, y: 100, width: 50, height: 50))).tab == left.id, "on the page")
        #expect(doc.tabsForDrawing(box(CGRect(x: 850, y: 100, width: 100, height: 40))).tab == left.id, "a note just to its right")
        #expect(doc.tabsForDrawing(box(CGRect(x: 1080, y: 100, width: 100, height: 40))).tab == right.id, "nearer the other tab")
        #expect(doc.tabsForDrawing(box(CGRect(x: 0, y: 1200, width: 100, height: 40))).tab == nil, "far from every tab")
    }

    @Test func aDrawingAroundOneTabBelongsToItButAroundSeveralToNone() {
        let a = tab(0), b = tab(1200)
        let doc = CanvasDocument(nodes: [a, b])
        #expect(doc.tabsForDrawing(box(CGRect(x: -40, y: -40, width: 900, height: 700))).tab == a.id)
        #expect(doc.tabsForDrawing(box(CGRect(x: -40, y: -40, width: 2100, height: 700))) == (nil, nil), "a region around a tree")
    }

    @Test func anArrowFromTabToTabBelongsToBoth() {
        let a = tab(0), b = tab(1200)
        let doc = CanvasDocument(nodes: [a, b])
        let between = doc.tabsForDrawing(arrow(CGPoint(x: 790, y: 300), CGPoint(x: 1190, y: 300)))
        #expect(between.tab == a.id && between.endTab == b.id)
        let pointing = doc.tabsForDrawing(arrow(CGPoint(x: 1000, y: 900), CGPoint(x: 1300, y: 590)))
        #expect(pointing.tab == b.id && pointing.endTab == nil, "an arrow pointing at a tab belongs to it")
    }

    @Test func aFoldedAwayTabTakesNoNewDrawings() {
        let parent = tab(0), child = tab(1200, parent: parent.id)
        let doc = CanvasDocument(nodes: [parent, child])
        let note = box(CGRect(x: 1300, y: 100, width: 50, height: 50))
        #expect(doc.tabsForDrawing(note, visible: [parent.id]).tab == nil, "the folded child is passed over; the parent is too far")
        #expect(doc.tabsForDrawing(note).tab == child.id)
    }

    @Test func drawingsMoveWithTheirTabs() {
        var a = tab(0)
        var note = box(CGRect(x: 850, y: 100, width: 100, height: 40))
        var loose = box(CGRect(x: 0, y: 2000, width: 10, height: 10))
        note.tabID = a.id
        loose.tabID = nil
        let before = CanvasDocument(nodes: [a], annotations: [note, loose])
        var after = before
        a.frame = a.frame.offsetBy(dx: 300, dy: -50)
        after.nodes = [a]
        after.followTabs(from: before)
        #expect(after.annotation(note.id)?.rect.origin == CGPoint(x: 1150, y: 50))
        #expect(after.annotation(loose.id)?.rect == loose.rect, "a drawing of no tab stays")

        // Wider: the note on the right keeps its distance to the right edge.
        var wider = after
        wider.nodes[0].frame.size.width += 200
        wider.followTabs(from: after)
        #expect(wider.annotation(note.id)?.rect.minX == 1350)

        // Dragged together with its tab: moved once, not twice.
        var dragged = wider
        dragged.nodes[0].frame = dragged.nodes[0].frame.offsetBy(dx: 10, dy: 0)
        dragged.annotations[0].translate(by: CGPoint(x: 10, y: 0))
        dragged.followTabs(from: wider)
        #expect(dragged.annotation(note.id)?.rect.minX == 1360)
    }

    @Test func anArrowBetweenTwoTabsStretches() {
        let a = tab(0), b = tab(1200)
        var link = Annotation(kind: .arrow, points: [CGPoint(x: 800, y: 300), CGPoint(x: 1000, y: 300), CGPoint(x: 1200, y: 300)])
        link.tabID = a.id
        link.endTabID = b.id
        let before = CanvasDocument(nodes: [a, b], annotations: [link])
        var after = before
        after.nodes[1].frame = after.nodes[1].frame.offsetBy(dx: 0, dy: 400)
        after.followTabs(from: before)
        let points = after.annotations[0].points
        #expect(points[0] == CGPoint(x: 800, y: 300), "the start stays with the tab that didn't move")
        #expect(points[1] == CGPoint(x: 1000, y: 500), "halfway along, half the way")
        #expect(points[2] == CGPoint(x: 1200, y: 700))
    }

    @Test func aStraightArrowBetweenTabsNeverCutsAcrossThem() {
        // B sits below A, joined by an arrow from A's bottom edge to B's top edge. Tidy Up puts B to A's right.
        let a = tab(0), b = tab(0, 1400)
        var link = arrow(CGPoint(x: 400, y: 610), CGPoint(x: 400, y: 1390))
        link.tabID = a.id
        link.endTabID = b.id
        let before = CanvasDocument(nodes: [a, b], annotations: [link])
        var after = before
        after.nodes[1].frame = CGRect(x: 1200, y: 0, width: 800, height: 600)
        after.followTabs(from: before)
        let points = after.annotations[0].points
        #expect(abs(points[0].x - 810) < 0.001, "it leaves A on the side facing B, 10 points out as before")
        #expect(abs(points[1].x - 1190) < 0.001, "and meets B on the side facing A")
        #expect((0 ... 600).contains(points[0].y) && (0 ... 600).contains(points[1].y))

        // Barely moved: barely changes.
        var nudged = before
        nudged.nodes[1].frame = nudged.nodes[1].frame.offsetBy(dx: 10, dy: 0)
        nudged.followTabs(from: before)
        #expect(nudged.annotations[0].points[0].distance(to: CGPoint(x: 400, y: 610)) < 0.5)
        #expect(nudged.annotations[0].points[1].distance(to: CGPoint(x: 410, y: 1390)) < 0.5)
    }

    @Test func closingATabClosesItsDrawingsAndReopeningBringsThemBack() {
        let a = tab(0), b = tab(1200)
        var note = box(CGRect(x: 850, y: 100, width: 100, height: 40))
        note.tabID = a.id
        var link = arrow(CGPoint(x: 800, y: 300), CGPoint(x: 1200, y: 300))
        link.tabID = a.id
        link.endTabID = b.id
        var doc = CanvasDocument(nodes: [a, b], annotations: [note, link], groups: [TabGroup(title: "Notes", members: [a.id, note.id, b.id])])
        doc.close([a.id], remember: 10)
        #expect(doc.annotations.isEmpty, "its note and the arrow to it close with it")
        doc.reopenLastClosed()
        #expect(Set(doc.annotations.map(\.id)) == [note.id, link.id])
        #expect(doc.annotation(link.id)?.endTabID == b.id)
        #expect(doc.groups.first?.members.contains(note.id) == true, "back in its group")

        doc.close([b.id], remember: 10)
        doc.close([a.id], remember: 10)
        doc.reopenLastClosed()
        #expect(doc.annotation(link.id) == nil, "the arrow went with the first of its tabs to close")
        doc.reopenLastClosed()
        #expect(doc.annotation(link.id)?.tabID == a.id && doc.annotation(link.id)?.endTabID == b.id)
    }

    @Test func drawingsOnPrivateTabsAreNeverSaved() {
        let root = tab(0), secret = tab(1200, isPrivate: true)
        var mine = box(CGRect(x: 100, y: 100, width: 10, height: 10))
        mine.tabID = root.id
        var theirs = box(CGRect(x: 1300, y: 100, width: 10, height: 10))
        theirs.tabID = secret.id
        let doc = CanvasDocument(nodes: [root, secret], annotations: [mine, theirs])
        #expect(doc.withoutPrivateTabs().annotations.map(\.id) == [mine.id])
    }

    @Test func drawingsInOlderFilesAreAttachedOnceWhenLoaded() throws {
        let a = tab(0)
        let note = box(CGRect(x: 850, y: 100, width: 100, height: 40))
        var old = CanvasDocument(version: 2, nodes: [a], annotations: [note])
        var data = try JSONEncoder().encode(old)
        #expect(try JSONDecoder().decode(CanvasDocument.self, from: data).annotations[0].tabID == a.id)

        old.version = CanvasDocument.currentVersion
        data = try JSONEncoder().encode(old)
        #expect(try JSONDecoder().decode(CanvasDocument.self, from: data).annotations[0].tabID == nil,
                "a current file is taken as it is: a drawing left without a tab stays that way")
    }

    @Test func linksAreSavedAndOnlyWhenSet() throws {
        let a = tab(0)
        var note = box(CGRect(x: 850, y: 100, width: 100, height: 40))
        note.tabID = a.id
        let plain = box(.zero)
        let data = try JSONEncoder().encode(CanvasDocument(nodes: [a], annotations: [note, plain]))
        let loaded = try JSONDecoder().decode(CanvasDocument.self, from: data)
        #expect(loaded.annotations.map(\.tabID) == [a.id, nil])
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("staysOnCanvas") && !text.contains("endTabID"))
    }

    @Test func aDrawingSetToStayIsLeftAlone() {
        let a = tab(0)
        var note = box(CGRect(x: 850, y: 100, width: 100, height: 40))
        note.staysOnCanvas = true
        var doc = CanvasDocument(nodes: [a], annotations: [note])
        doc.attachDrawings([note.id])
        #expect(doc.annotations[0].tabID == nil)
        doc.annotations[0].staysOnCanvas = false
        doc.attachDrawings([note.id])
        #expect(doc.annotations[0].tabID == a.id)
    }

    @Test func linksToTabsThatAreGoneAreDropped() {
        let a = UUID(), b = UUID()
        var link = arrow(.zero, CGPoint(x: 10, y: 0))
        link.tabID = a
        link.endTabID = b
        link.keepAttachments(to: [b])
        #expect(link.tabID == b && link.endTabID == nil, "an arrow left with one tab belongs to that one")
        var doc = CanvasDocument(nodes: [], annotations: [link])
        doc = doc.sanitized()
        #expect(doc.annotations[0].tabID == nil)
    }
}
