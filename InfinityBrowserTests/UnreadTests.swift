import AppKit
import CanvasCore
import SwiftUI
import Testing
@testable import InfinityBrowser

/// A tab opened in the background is unread until it becomes the tab you're on.
@MainActor
@Suite struct UnreadTests {
    private func store(_ config: String = #"{ "focusMode": { "animationDuration": 0, "peekSeconds": 0 }, "spawn": { "animate": false, "autoLayout": "off" } }"#)
        -> (CanvasStore, page: UUID) {
        let store = makeStore(config: config)
        store.viewSize = CGSize(width: 1400, height: 900)
        let page = store.addNode(url: "https://page.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        return (store, page)
    }

    @Test func aLinkOpenedInTheBackgroundIsUnreadAndOneOpenedInFrontIsNot() throws {
        let (store, page) = store()
        let behind = try #require(store.openChild(of: page, url: "https://behind.example", focus: .background))
        #expect(store.node(behind)?.isUnread == true)
        #expect(store.currentTab == page, "you stay where you were")
        let front = try #require(store.openChild(of: page, url: "https://front.example", focus: .reveal))
        #expect(store.node(front)?.isUnread == false)
        #expect(store.node(page)?.isUnread == false, "a tab you made yourself is never unread")
    }

    @Test func goingToATabReadsIt() throws {
        let (store, page) = store()
        let child = try #require(store.openChild(of: page, url: "https://child.example", focus: .background))
        store.jumpToTab(child)
        #expect(store.node(child)?.isUnread == false)
    }

    @Test func aLinkOpenedBehindAPageInFocusModeStaysUnread() throws {
        let (store, page) = store()
        store.enterFocusMode(page)
        let child = try #require(store.openChild(of: page, url: "https://child.example", focus: .background))
        #expect(store.focusModeTabID == page)
        #expect(store.node(child)?.isUnread == true)
        store.switchFocusMode(to: child)
        #expect(store.node(child)?.isUnread == false)
    }

    @Test func nextUnreadReadsThemInOrderAndBackReturns() throws {
        let (store, page) = store()
        let first = try #require(store.openChild(of: page, url: "https://first.example", focus: .background))
        let second = try #require(store.openChild(of: page, url: "https://second.example", focus: .background))
        store.goToNextUnread()
        #expect(store.currentTab == first)
        store.goToNextUnread()
        #expect(store.currentTab == second)
        #expect(!store.hasUnread)
        store.goBack()
        #expect(store.currentTab == first, "Back goes back along the way you read")
    }

    @Test func markAsUnreadKeepsATabForLater() throws {
        let (store, page) = store()
        let child = try #require(store.openChild(of: page, url: "https://child.example", focus: .reveal))
        #expect(store.currentTab == child)
        #expect(store.canMarkUnread)
        store.markAsUnread()
        #expect(store.node(child)?.isUnread == true, "even the tab you're on, until you come back to it")
        #expect(!store.canMarkUnread)
        store.jumpToTab(page)
        #expect(store.node(child)?.isUnread == true)
        store.jumpToTab(child)
        #expect(store.node(child)?.isUnread == false)
    }

    @Test func openingTheCanvasAgainDoesNotReadTheTabYouWereOn() throws {
        let environment = AppEnvironment.testing()
        let store = CanvasStore(environment: environment)
        store.document = CanvasDocument()
        let page = store.addNode(url: "https://page.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: page, url: "https://child.example", focus: .reveal))
        store.markAsUnread()
        store.saveNow()

        let relaunched = CanvasStore(environment: environment)
        #expect(relaunched.activeNodeID == child)
        #expect(relaunched.node(child)?.isUnread == true, "kept for later, still unread")
    }

    @Test func aTreeCountsItsUnreadTabsAndCanBeMarkedRead() throws {
        let (store, page) = store()
        for i in 0..<3 { store.openChild(of: page, url: "https://c\(i).example", focus: .background) }
        #expect(store.trees.first?.unreadCount == 3)
        store.markTreeRead(page)
        #expect(store.trees.first?.unreadCount == 0)
        #expect(!store.hasUnread)
    }

    // MARK: Arrows at the edge

    @Test func onlyUnreadTabsOfYourTreeThatAreOffScreenGetAnArrow() throws {
        let (store, page) = store()
        store.camera = Camera(origin: .zero, zoom: 1)
        let near = try #require(store.openChild(of: page, url: "https://near.example", focus: .background,
                                                at: CGRect(x: 900, y: 0, width: 400, height: 300)))
        let far = try #require(store.openChild(of: page, url: "https://far.example", focus: .background,
                                               at: CGRect(x: 5000, y: 0, width: 400, height: 300)))
        let other = store.addNode(url: "https://other.example", frame: CGRect(x: -5000, y: 0, width: 400, height: 300))
        let otherChild = try #require(store.openChild(of: other, url: "https://x.example", focus: .background,
                                                      at: CGRect(x: -6000, y: 0, width: 400, height: 300)))
        store.selection = [page]
        store.activeNodeID = page
        let screen = CGRect(origin: .zero, size: store.viewSize)
        #expect(store.offScreenUnread(in: screen).map(\.id) == [far], "not \(near) (on screen) or \(otherChild) (another tree)")
    }

    @Test func anArrowSitsAtTheEdgeTowardItsTab() {
        let right = BrowserNode(frame: CGRect(x: 5000, y: 400, width: 200, height: 100), title: "Right")
        let markers = UnreadArrows.markers(for: [right], camera: Camera(origin: .zero, zoom: 1), size: CGSize(width: 1000, height: 900),
                                           insets: EdgeInsets(top: 100, leading: 20, bottom: 100, trailing: 20))
        let marker = try? #require(markers.first)
        #expect(markers.count == 1)
        #expect(marker?.point.x == 980, "at the right edge of the free area")
        #expect(abs(marker?.angle ?? 1) < 0.01, "pointing right")
    }

    @Test func arrowsThatWouldOverlapBecomeOne() {
        let a = BrowserNode(frame: CGRect(x: 5000, y: 400, width: 200, height: 100), title: "A")
        let b = BrowserNode(frame: CGRect(x: 5000, y: 460, width: 200, height: 100), title: "B")
        let c = BrowserNode(frame: CGRect(x: -5000, y: 400, width: 200, height: 100), title: "C")
        let markers = UnreadArrows.markers(for: [a, b, c], camera: Camera(origin: .zero, zoom: 1), size: CGSize(width: 1000, height: 900),
                                           insets: EdgeInsets(top: 100, leading: 20, bottom: 100, trailing: 20))
        #expect(markers.map(\.titles) == [["A", "B"], ["C"]])
        #expect(markers.first?.target == a.id, "it goes to the first of them")
    }
}
