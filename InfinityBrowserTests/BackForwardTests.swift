import AppKit
import CanvasCore
import Testing
@testable import InfinityBrowser

/// Back and Forward go between pages, then between the tabs you went to.
@MainActor
@Suite struct BackForwardTests {
    /// parent → child, and a tree of its own.
    private func family(config: String = "{}") -> (CanvasStore, parent: UUID, child: UUID, other: UUID) {
        let store = makeStore(config: #"{ "focusMode": { "animationDuration": 0, "peekSeconds": 0 }, "spawn": { "animate": false, "autoLayout": "off" } }"#)
        let size = CGSize(width: 800, height: 600)
        let parent = store.addNode(url: "https://parent.example", frame: CGRect(origin: .zero, size: size))
        let child = store.addNode(url: "https://child.example", frame: CGRect(origin: CGPoint(x: 1200, y: 0), size: size))
        let other = store.addNode(url: "https://other.example", frame: CGRect(origin: CGPoint(x: 0, y: 2000), size: size))
        store.connect(child, to: parent)
        store.tabTrail = TabTrail()
        store.selection = []
        store.activeNodeID = nil
        return (store, parent, child, other)
    }

    /// Clicking a tab makes it the one you're on.
    private func click(_ id: UUID, in store: CanvasStore) {
        store.selection = [id]
        store.activeNodeID = id
    }

    @Test func backAfterAJumpGoesBackToWhereYouWere() {
        let (store, _, child, other) = family()
        click(child, in: store)
        store.jumpToTab(other) // ⌘K
        #expect(store.currentTab == other)
        store.goBack()
        #expect(store.currentTab == child)
        #expect(store.selection == [child])
        store.goForward()
        #expect(store.currentTab == other)
    }

    @Test func aTabYouDidntComeToFromAnywhereGoesBackToItsParent() {
        let (store, parent, child, _) = family()
        click(child, in: store)
        #expect(store.tabBefore(child) == parent)
        store.goBack()
        #expect(store.currentTab == parent)
        #expect(store.tabAfter(parent) == child, "and Forward comes back")
        store.goForward()
        #expect(store.currentTab == child)
    }

    @Test func aTreeYouCameToFromNowhereHasNothingBehindIt() {
        let (store, _, _, other) = family()
        click(other, in: store)
        #expect(store.tabBefore(other) == nil)
        store.goBack()
        #expect(store.currentTab == other)
    }

    @Test func closedTabsAreSkipped() {
        let (store, parent, child, other) = family()
        click(parent, in: store)
        click(other, in: store)
        click(child, in: store)
        store.closeNodes([other], remember: false)
        store.goBack()
        #expect(store.currentTab == parent)
    }

    @Test func inFocusModeBackFillsTheWindowWithTheTabYouCameFrom() {
        let (store, parent, child, other) = family()
        store.enterFocusMode(child, animated: false)
        store.focusNode(other)
        #expect(store.focusModeTabID == other)
        store.goBack()
        #expect(store.focusModeTabID == child)
        store.goBack()
        #expect(store.focusModeTabID == parent, "then to the tab it was opened from")
        store.goForward()
        #expect(store.focusModeTabID == child)
        store.goForward()
        #expect(store.focusModeTabID == other)
    }

    @Test func findTabListsTheTabYouWereJustOnFirst() {
        let (store, parent, child, other) = family()
        click(parent, in: store)
        click(child, in: store)
        click(other, in: store)
        #expect(store.recentTabs == [child, parent])

        let p = UUID(), c = UUID(), r = UUID(), r2 = UUID()
        let order = TabSwitcher.emptyQueryOrder(recent: [r, p, r2], relatives: [(p, .parent), (c, .child)])
        #expect(order.map(\.id) == [r, p, c, r2])
        #expect(order.map(\.relation) == [.recent, .family(.parent), .family(.child), .recent])
        // The last tab you were on is often the parent: it comes first, named as the parent.
        let back = TabSwitcher.emptyQueryOrder(recent: [p, r], relatives: [(p, .parent), (c, .child)])
        #expect(back.map(\.id) == [p, c, r])
        #expect(back.first?.relation == .family(.parent))
    }
}

/// Scrolling over the canvas pans it, except over the page you're working in.
@MainActor
@Suite struct ScrollRoutingTests {
    private struct Setup {
        let store: CanvasStore
        let canvas: CanvasView
        let parent: UUID
        let child: UUID
        let container: NSView
    }

    private func setUp(config: String = #"{ "spawn": { "autoLayout": "off" } }"#) -> Setup {
        let store = makeStore(config: config)
        let size = CGSize(width: 600, height: 400)
        let parent = store.addNode(url: "https://parent.example", frame: CGRect(origin: CGPoint(x: 40, y: 40), size: size))
        let child = store.addNode(url: "https://child.example", frame: CGRect(origin: CGPoint(x: 800, y: 40), size: size))
        store.connect(child, to: parent)
        store.camera = Camera(origin: .zero, zoom: 1)
        store.selection = []
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 1600, height: 900))
        let canvas = CanvasView(store: store)
        canvas.frame = container.bounds
        container.addSubview(canvas)
        canvas.syncNodes()
        canvas.layout()
        return Setup(store: store, canvas: canvas, parent: parent, child: child, container: container)
    }

    /// A point inside a tab's page, in the canvas's coordinates.
    private func onPage(_ id: UUID, _ setup: Setup) -> CGPoint {
        let frame = setup.store.node(id)!.frame
        return setup.store.camera.toScreen(CGPoint(x: frame.midX, y: frame.midY + 40))
    }

    @Test func scrollingPansExceptOverTheSelectedPage() {
        let setup = setUp()
        #expect(setup.canvas.scrollTarget(at: onPage(setup.parent, setup)) == .canvas)
        setup.store.selection = [setup.parent]
        #expect(setup.canvas.scrollTarget(at: onPage(setup.parent, setup)) == .page)
        #expect(setup.canvas.scrollTarget(at: onPage(setup.child, setup)) == .canvas)
        #expect(setup.canvas.scrollTarget(at: CGPoint(x: 700, y: 800)) == .canvas, "empty canvas")
        setup.store.selection = [setup.parent, setup.child]
        #expect(setup.canvas.scrollTarget(at: onPage(setup.parent, setup)) == .canvas, "several selected: no page is being read")
    }

    @Test func overATabsHeaderScrollingPans() throws {
        let setup = setUp()
        setup.store.selection = [setup.parent]
        let header = try #require(setup.canvas.nodeViews[setup.parent]?.header)
        let point = setup.canvas.convert(NSPoint(x: header.bounds.midX, y: header.bounds.midY), from: header)
        #expect(setup.canvas.scrollTarget(at: point) == .canvas)
    }

    @Test func everyPageCanScrollIfYouWantItTo() {
        let setup = setUp(config: #"{ "spawn": { "autoLayout": "off" }, "camera": { "pageScrolling": "any" } }"#)
        #expect(setup.canvas.scrollTarget(at: onPage(setup.child, setup)) == .page)
    }

    @Test func zoomedOutScrollingAlwaysPans() {
        let setup = setUp()
        setup.store.selection = [setup.parent]
        setup.store.camera = Camera(origin: .zero, zoom: 0.3)
        setup.canvas.layout()
        #expect(setup.canvas.scrollTarget(at: onPage(setup.parent, setup)) == .canvas)
    }

    /// A tab's ‹ says where it goes when it would leave the page.
    @Test func backSaysWhichTabItGoesTo() throws {
        let setup = setUp()
        setup.store.tabTrail = TabTrail()
        setup.store.selection = [setup.child]
        setup.store.activeNodeID = setup.child
        let view = try #require(setup.canvas.nodeViews[setup.child])
        view.refreshBackForward()
        let parentName = try #require(setup.store.node(setup.parent)?.displayName)
        #expect(view.header.backButton.isEnabled)
        #expect(view.header.backButton.toolTip == "Back to \(parentName)")
        #expect(view.header.forwardButton.isEnabled == false)
    }
}
