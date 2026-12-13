import Foundation
import Testing
@testable import CanvasCore

@Suite struct HibernationTests {
    private func tabs(_ count: Int, onScreen: Set<Int> = [], pinned: Set<Int> = []) -> [HibernationPolicy.Tab] {
        (0..<count).map { HibernationPolicy.Tab(id: UUID(), lastSeen: Double($0), onScreen: onScreen.contains($0), pinned: pinned.contains($0)) }
    }

    @Test func nothingHappensWithinBudget() {
        #expect(HibernationPolicy.tabsToHibernate(tabs(5), maxLive: 5, minimumAge: 0, now: 100).isEmpty)
    }

    @Test func zeroMeansNever() {
        #expect(HibernationPolicy.tabsToHibernate(tabs(50), maxLive: 0, minimumAge: 0, now: 100).isEmpty)
    }

    @Test func leastRecentlySeenGoFirst() {
        let live = tabs(6)
        let chosen = HibernationPolicy.tabsToHibernate(live.shuffled(), maxLive: 4, minimumAge: 0, now: 100)
        #expect(chosen == [live[0].id, live[1].id])
    }

    @Test func visiblePinnedAndRecentTabsAreKept() {
        let live = tabs(6, onScreen: [0], pinned: [1])
        // Tab 5 was seen at t=5, only 1 s ago: too recent.
        let chosen = HibernationPolicy.tabsToHibernate(live, maxLive: 1, minimumAge: 2, now: 6)
        #expect(chosen == [live[2].id, live[3].id, live[4].id])
    }
}
