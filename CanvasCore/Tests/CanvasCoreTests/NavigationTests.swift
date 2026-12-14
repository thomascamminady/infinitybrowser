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
