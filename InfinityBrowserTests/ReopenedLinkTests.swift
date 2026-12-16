import CanvasCore
import Foundation
import Testing
@testable import InfinityBrowser

/// ⌘-clicking a link a page already opened gives you that tab back, not a second copy.
@MainActor
@Suite struct ReopenedLinkTests {
    private static let quiet = #"{ "focusMode": { "animationDuration": 0, "peekSeconds": 0, "newTabs": "follow" }, "spawn": { "animate": false, "autoLayout": "off" } }"#

    private func store(_ config: String = quiet) -> (CanvasStore, page: UUID) {
        let store = makeStore(config: config)
        let page = store.addNode(url: "https://page.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        store.selection = [page]
        store.activeNodeID = page
        return (store, page)
    }

    @Test func theSameLinkTwiceIsOneTabUnreadAgain() throws {
        let (store, page) = store()
        let first = try #require(store.openLink(from: page, url: "https://a.example/x", focus: .background))
        store.jumpToTab(first)
        store.jumpToTab(page)
        #expect(store.node(first)?.isUnread == false)
        let again = store.openLink(from: page, url: "https://a.example/x/", focus: .background)
        #expect(again == first)
        #expect(store.document.nodes.count == 2, "no copy")
        #expect(store.node(first)?.isUnread == true, "back on your reading list")
        #expect(store.currentTab == page, "and you stay where you were")
    }

    @Test func inFrontItGoesToThatTab() throws {
        let (store, page) = store()
        let first = try #require(store.openLink(from: page, url: "https://a.example/x", focus: .background))
        let nodesBefore = store.document.nodes.map(\.id)
        #expect(store.openLink(from: page, url: "https://a.example/x", focus: .reveal) == first)
        #expect(store.currentTab == first)
        #expect(store.node(first)?.isUnread == false)
        #expect(store.document.nodes.map(\.id) == nodesBefore, "nothing was made")
    }

    @Test func anotherPageOrATabThatMovedOnOpensANewTab() throws {
        let (store, page) = store()
        let first = try #require(store.openLink(from: page, url: "https://a.example/x", focus: .background))
        let other = try #require(store.openLink(from: page, url: "https://a.example/y", focus: .background))
        #expect(other != first)
        store.updateNodeMetadata(first, url: "https://a.example/somewhere-else", title: nil)
        let fresh = try #require(store.openLink(from: page, url: "https://a.example/x", focus: .background))
        #expect(fresh != first, "that tab is on another page now")
        #expect(store.document.nodes.count == 4)
    }

    @Test func aCopyIsStillACopy() throws {
        let (store, page) = store()
        let first = try #require(store.openLink(from: page, url: "https://a.example/x", focus: .background))
        let copy = try #require(store.openChild(of: page, url: "https://a.example/x", focus: .background))
        #expect(copy != first, "Open Copy as Child and window.open() always make a tab")
    }

    @Test func aTabInACollapsedBranchComesBackIntoView() throws {
        let (store, page) = store()
        let first = try #require(store.openLink(from: page, url: "https://a.example/x", focus: .background))
        store.perform("Collapse") { doc in if let i = doc.nodeIndex(page) { doc.nodes[i].isCollapsed = true } }
        #expect(!store.structure.visibleIDs.contains(first))
        store.openLink(from: page, url: "https://a.example/x", focus: .background)
        #expect(store.structure.visibleIDs.contains(first))
    }

    @Test func inFocusModeItLightsUpBehindYouAndFollowsInFront() throws {
        let (store, page) = store()
        let first = try #require(store.openLink(from: page, url: "https://a.example/x", focus: .background))
        store.enterFocusMode(page)
        store.setUnread(false, [first])
        store.openLink(from: page, url: "https://a.example/x", focus: .background)
        #expect(store.focusModeTabID == page)
        #expect(store.focusBarHighlight == first)
        #expect(store.node(first)?.isUnread == true)
        store.openLink(from: page, url: "https://a.example/x", focus: .reveal)
        #expect(store.focusModeTabID == first)
        #expect(store.document.nodes.count == 2)
    }

    @Test func turnedOffEveryClickMakesATab() throws {
        let (store, page) = store(#"{ "spawn": { "animate": false, "autoLayout": "off", "reuseOpenLinks": false } }"#)
        let first = store.openLink(from: page, url: "https://a.example/x", focus: .background)
        let second = store.openLink(from: page, url: "https://a.example/x", focus: .background)
        #expect(first != second)
        #expect(ConfigTemplate.docs["spawn.reuseOpenLinks"] != nil)
    }
}
