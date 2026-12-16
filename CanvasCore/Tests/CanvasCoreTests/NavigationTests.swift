import Foundation
import Testing
@testable import CanvasCore

@Suite struct TabTrailTests {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    private func all(_ id: UUID) -> Bool { true }

    @Test func backAndForwardRetraceTheTabsYouWentTo() {
        var trail = TabTrail()
        for id in [a, b, c] { trail.visit(id) }
        #expect(trail.current == c)
        #expect(trail.previous(existing: all) == b, "peeking doesn't move")
        #expect(trail.current == c)
        #expect(trail.back(existing: all) == b)
        #expect(trail.back(existing: all) == a)
        #expect(trail.back(existing: all) == nil)
        #expect(trail.forward(existing: all) == b)
        #expect(trail.next(existing: all) == c)
    }

    @Test func goingSomewhereNewDropsWhatWasAhead() {
        var trail = TabTrail()
        for id in [a, b, c] { trail.visit(id) }
        _ = trail.back(existing: all)
        trail.visit(d)
        #expect(trail.visits == [a, b, d])
        #expect(trail.next(existing: all) == nil)
        #expect(trail.previous(existing: all) == b)
    }

    @Test func visitingTheTabYoureOnChangesNothing() {
        var trail = TabTrail()
        trail.visit(a)
        trail.visit(a)
        #expect(trail.visits == [a])
        // Back lands on a tab; it becomes the active one, which "visits" it again.
        trail.visit(b)
        _ = trail.back(existing: all)
        trail.visit(a)
        #expect(trail.visits == [a, b])
        #expect(trail.next(existing: all) == b)
    }

    @Test func closedTabsAreSkipped() {
        var trail = TabTrail()
        for id in [a, b, c] { trail.visit(id) }
        let open: (UUID) -> Bool = { $0 != b }
        #expect(trail.back(existing: open) == a)
        #expect(trail.forward(existing: open) == c)
    }

    @Test func aTabVisitedTwiceIsntItsOwnPrevious() {
        var trail = TabTrail()
        for id in [a, b, a] { trail.visit(id) }
        #expect(trail.previous(existing: all) == b)
        _ = trail.back(existing: all)
        #expect(trail.previous(existing: all) == a)
    }

    /// Back from a tab you didn't come to from anywhere goes to its parent, put in just before it,
    /// so Forward comes back.
    @Test func goingBackToTheParentKeepsTheWayForward() {
        var trail = TabTrail()
        trail.visit(c)
        trail.back(to: a)
        #expect(trail.current == a)
        #expect(trail.next(existing: all) == c)
        var fresh = TabTrail()
        fresh.back(to: a)
        #expect(fresh.visits == [a])
    }

    @Test func recentTabsAreMostRecentFirstAndOnce() {
        var trail = TabTrail()
        for id in [a, b, c, a, d] { trail.visit(id) }
        #expect(trail.recent(excluding: d, existing: all) == [a, c, b])
        #expect(trail.recent(excluding: d, existing: { $0 != c }) == [a, b])
    }

    @Test func theTrailIsBounded() {
        var trail = TabTrail()
        for _ in 0 ..< TabTrail.limit + 50 { trail.visit(UUID()) }
        #expect(trail.visits.count == TabTrail.limit)
        #expect(trail.position == TabTrail.limit - 1)
    }
}

@Suite struct ScrollLatchTests {
    /// A trackpad gesture is decided when it starts and keeps going there, momentum included.
    @Test func aTrackpadGestureKeepsItsTarget() {
        var latch = ScrollLatch()
        var asked = 0
        func decide(_ target: ScrollLatch.Target) -> () -> ScrollLatch.Target { { asked += 1; return target } }
        #expect(latch.target(at: 0, beginsGesture: true, hasPhases: true, decide: decide(.canvas)) == .canvas)
        // A page slides under the pointer: the pan goes on.
        #expect(latch.target(at: 0.1, beginsGesture: false, hasPhases: true, decide: decide(.page)) == .canvas)
        #expect(latch.target(at: 2, beginsGesture: false, hasPhases: true, decide: decide(.page)) == .canvas, "momentum")
        #expect(asked == 1)
        // The next gesture starts over a page.
        #expect(latch.target(at: 3, beginsGesture: true, hasPhases: true, decide: decide(.page)) == .page)
        #expect(latch.target(at: 3.1, beginsGesture: false, hasPhases: true, decide: decide(.canvas)) == .page)
    }

    /// A mouse wheel has no phases: clicks close together are one gesture.
    @Test func wheelClicksCloseTogetherAreOneGesture() {
        var latch = ScrollLatch()
        #expect(latch.target(at: 0, beginsGesture: false, hasPhases: false) { .page } == .page)
        #expect(latch.target(at: 0.2, beginsGesture: false, hasPhases: false) { .canvas } == .page)
        #expect(latch.target(at: 0.4, beginsGesture: false, hasPhases: false) { .canvas } == .page)
        #expect(latch.target(at: 1.5, beginsGesture: false, hasPhases: false) { .canvas } == .canvas)
    }
}

/// Tabs opened in the background stay unread until you go to them; Next Unread reads them in order.
@Suite struct UnreadTests {
    private let frame = CGRect(x: 0, y: 0, width: 800, height: 600)

    @Test func anUnreadTabIsSavedAsUnreadAndAReadOneSaysNothing() throws {
        let doc = CanvasDocument(nodes: [BrowserNode(frame: frame, url: "https://a.example", isUnread: true),
                                         BrowserNode(frame: frame, url: "https://b.example")])
        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: data)
        #expect(decoded.nodes.map(\.isUnread) == [true, false])
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.components(separatedBy: "isUnread").count == 2, "only the unread tab carries the key")
    }

    /// A → (B → D, C), and a second tree E started later.
    private func forest(unread: Set<String>) -> (CanvasDocument, [String: UUID]) {
        let t = Date(timeIntervalSince1970: 1_000)
        var ids: [String: UUID] = [:]
        for name in ["A", "B", "C", "D", "E"] { ids[name] = UUID() }
        func node(_ name: String, parent: String?, at seconds: Double) -> BrowserNode {
            BrowserNode(id: ids[name]!, parentID: parent.map { ids[$0]! }, frame: frame, url: "https://\(name).example",
                        createdAt: t + seconds, isUnread: unread.contains(name))
        }
        let doc = CanvasDocument(nodes: [node("E", parent: nil, at: 10), node("A", parent: nil, at: 0), node("B", parent: "A", at: 1),
                                         node("C", parent: "A", at: 2), node("D", parent: "B", at: 3)])
        return (doc, ids)
    }

    @Test func readingOrderGoesTreeByTreeTopDown() {
        let (doc, ids) = forest(unread: [])
        #expect(doc.readingOrder == ["A", "B", "D", "C", "E"].map { ids[$0]! })
    }

    @Test func nextUnreadReadsWhatYouOpenedFromHereFirst() {
        let (doc, ids) = forest(unread: ["C", "D", "E"])
        #expect(doc.nextUnread(after: ids["B"]) == ids["D"], "B's own child before its sibling")
        #expect(doc.nextUnread(after: ids["D"]) == ids["C"])
        #expect(doc.nextUnread(after: ids["C"]) == ids["E"], "then the next tree")
        #expect(doc.nextUnread(after: ids["E"]) == ids["D"], "and around again")
        #expect(doc.nextUnread(after: nil) == ids["D"], "from nowhere: the first one")
    }

    @Test func nextUnreadSkipsTheTabYoureOnAndKnowsWhenItsDone() {
        let (doc, ids) = forest(unread: ["C"])
        #expect(doc.nextUnread(after: ids["C"]) == nil, "the only unread tab is this one")
        #expect(forest(unread: []).0.nextUnread(after: ids["A"]) == nil)
    }
}

@Suite struct UnreadUndoTests {
    /// Undo restores the canvas, not the dots: what you have read since stays read.
    @Test func undoKeepsWhatYouHaveReadSince() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let tab = BrowserNode(frame: frame, url: "https://a.example", isUnread: true)
        let before = CanvasDocument(nodes: [tab])
        var now = before
        now.nodes[0].frame.origin.x = 500
        now.nodes[0].isUnread = false
        var restored = before
        restored.keepReadState(of: now)
        #expect(restored.nodes[0].frame.origin.x == 0, "the move is undone")
        #expect(restored.nodes[0].isUnread == false, "the read stays")
    }
}

/// ⌘-clicking a link a page already opened goes back to that tab.
@Suite struct ReopenedLinkTests {
    @Test func theSamePageIsTheSameWhicheverWayItIsWritten() {
        #expect(URLInput.sameAddress("https://en.wikipedia.org/wiki/Tree", "HTTPS://EN.Wikipedia.org/wiki/Tree"))
        #expect(URLInput.sameAddress("https://example.com", "https://example.com/"))
        #expect(URLInput.sameAddress("https://example.com/a/", "https://example.com/a"))
        #expect(URLInput.sameAddress("https://example.com:443/a", "https://example.com/a"))
        #expect(URLInput.sameAddress("http://example.com:80/", "http://example.com"))
    }

    @Test func anotherPageSectionOrQueryIsNot() {
        #expect(!URLInput.sameAddress("https://example.com/a", "https://example.com/b"))
        #expect(!URLInput.sameAddress("https://example.com/a", "https://example.com/a#history"))
        #expect(!URLInput.sameAddress("https://example.com/a?page=2", "https://example.com/a?page=3"))
        #expect(!URLInput.sameAddress("https://example.com/Wiki", "https://example.com/wiki"), "paths keep their case")
        #expect(!URLInput.sameAddress("http://example.com/", "https://example.com/"))
        #expect(!URLInput.sameAddress("", ""), "an empty new tab is no page")
    }

    @Test func theTabALinkOpenedIsFoundWhileItStaysOnThatPage() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let page = BrowserNode(frame: frame, url: "https://page.example")
        let opened = BrowserNode(parentID: page.id, frame: frame, url: "https://a.example/x")
        let movedOn = BrowserNode(parentID: page.id, frame: frame, url: "https://a.example/elsewhere")
        let grandchild = BrowserNode(parentID: opened.id, frame: frame, url: "https://b.example")
        let doc = CanvasDocument(nodes: [page, opened, movedOn, grandchild])
        #expect(doc.openedChild(of: page.id, url: "https://a.example/x/") == opened.id)
        #expect(doc.openedChild(of: page.id, url: "https://b.example") == nil, "only this page's own children")
        #expect(doc.openedChild(of: page.id, url: "https://a.example/y") == nil)
    }
}
