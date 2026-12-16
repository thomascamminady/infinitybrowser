import AppKit
import CanvasCore
import Testing
@testable import InfinityBrowser

/// Nothing left half-done may keep taking the clicks meant for tabs, pages and the canvas.
@MainActor
@Suite struct MouseCaptureTests {
    private struct Setup {
        let store: CanvasStore
        let canvas: CanvasView
        let container: NSView
        let parent: UUID
        let child: UUID
        /// Inside the parent tab's page, in the container's coordinates.
        let onParent: NSPoint
    }

    /// A parent and a child tab side by side, at full size.
    private func setUp() -> Setup {
        let store = makeStore(config: #"{ "performance": { "reduceMotion": "off" }, "spawn": { "autoLayout": "off" } }"#)
        let size = CGSize(width: 600, height: 400)
        let parent = store.addNode(url: "https://parent.example", frame: CGRect(origin: CGPoint(x: 40, y: 40), size: size))
        let child = store.addNode(url: "https://child.example", frame: CGRect(origin: CGPoint(x: 800, y: 40), size: size))
        store.connect(child, to: parent)
        store.camera = Camera(origin: .zero, zoom: 1)
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 1600, height: 900))
        let canvas = CanvasView(store: store)
        canvas.frame = container.bounds
        container.addSubview(canvas)
        canvas.syncNodes()
        canvas.layout()
        let onParent = canvas.convert(store.camera.toScreen(CGPoint(x: 340, y: 300)), to: container)
        return Setup(store: store, canvas: canvas, container: container, parent: parent, child: child, onParent: onParent)
    }

    private func tab(hitAt point: NSPoint, in setup: Setup) -> UUID? {
        setup.canvas.nodeView(containing: setup.canvas.hitTest(point))?.nodeID
    }

    /// A new tab grows out of its parent from fully transparent. While it does, it sits on top of
    /// the parent and must not take its clicks.
    @Test func aTabFadingInLetsClicksThroughToTheTabBelow() throws {
        let setup = setUp()
        let parentFrame = try #require(setup.store.node(setup.parent)?.frame)
        #expect(tab(hitAt: setup.onParent, in: setup) == setup.parent)

        setup.canvas.animateSpawn(setup.child, from: parentFrame, duration: 0.3)
        #expect(setup.canvas.nodeViews[setup.child]?.alphaValue == 0)
        #expect(setup.canvas.displayOverrides[setup.child] == parentFrame, "drawn over its parent")
        #expect(tab(hitAt: setup.onParent, in: setup) == setup.parent)
        #expect(setup.canvas.node(at: setup.canvas.convert(setup.onParent, from: setup.container)) == setup.parent)
    }

    /// Without display frames (window covered, on another Space, behind another canvas, screen
    /// locked), animations still end when their time is up.
    @Test func animationsEndOnTimeWithoutDisplayFrames() throws {
        let setup = setUp()
        let canvas = setup.canvas
        let parentFrame = try #require(setup.store.node(setup.parent)?.frame)
        canvas.animateSpawn(setup.child, from: parentFrame, duration: 0.3)
        canvas.focusTransition = FocusTransition(id: setup.parent, entering: false, from: .zero, to: .zero, worldWidth: 600,
                                                 start: CACurrentMediaTime(), duration: 0.3)
        #expect(canvas.isAnimating)

        canvas.completeExpiredAnimations(now: CACurrentMediaTime() + 0.1)
        #expect(canvas.isAnimating, "not yet")

        canvas.completeExpiredAnimations(now: CACurrentMediaTime() + 5)
        #expect(!canvas.isAnimating)
        #expect(canvas.nodeViews[setup.child]?.alphaValue == 1)
        #expect(canvas.displayOverrides[setup.child] == nil)
        #expect(canvas.focusTransition == nil)
        #expect(canvas.focusBackdrop.superview == nil, "nothing left covering the canvas")
    }

    /// The same, on its own: a canvas that isn't on screen still gets there by itself.
    @Test func anAnimationOffScreenFinishesByItself() async throws {
        let setup = setUp()
        let parentFrame = try #require(setup.store.node(setup.parent)?.frame)
        setup.canvas.animateSpawn(setup.child, from: parentFrame, duration: 0.05)
        let deadline = Date().addingTimeInterval(3)
        while setup.canvas.isAnimating, Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!setup.canvas.isAnimating)
        #expect(setup.canvas.nodeViews[setup.child]?.alphaValue == 1)
    }

    /// A drag whose mouse-up went elsewhere made the canvas take every click. The next click ends
    /// it, so that click reaches the page again.
    @Test func aDragThatLostItsMouseUpEndsAtTheNextClick() {
        let setup = setUp()
        let canvas = setup.canvas
        canvas.interaction = .rubberBand(start: .zero, base: [])
        #expect(canvas.hitTest(setup.onParent) === canvas, "every click goes to the canvas")

        canvas.endStaleInteraction()
        #expect(!canvas.interaction.isActive)
        #expect(tab(hitAt: setup.onParent, in: setup) == setup.parent)
    }

    /// A lost drag out of a tab's ⊕ handle opens nothing.
    @Test func aLostConnectionDragOpensNoTab() {
        let setup = setUp()
        let count = setup.store.document.nodes.count
        setup.canvas.interaction = .connecting(source: setup.parent, start: .zero, moved: true)
        setup.canvas.endStaleInteraction()
        #expect(!setup.canvas.interaction.isActive)
        #expect(setup.store.document.nodes.count == count)
    }

    /// A lost drag of tabs keeps where they were put.
    @Test func aLostMoveIsKept() {
        let setup = setUp()
        let before = setup.store.document
        setup.canvas.interaction = .moving(start: .zero, before: before, ids: [setup.child])
        setup.store.document.nodes[1].frame.origin.x += 100
        setup.canvas.endStaleInteraction()
        #expect(!setup.canvas.interaction.isActive)
        #expect(setup.store.node(setup.child)?.frame.minX == 900)
    }

    /// Holding space pans instead of clicking. When the key-up goes elsewhere (the keyboard moved
    /// to a page or another window), the canvas lets go of space anyway.
    @Test func spaceIsLetGoWhenTheCanvasLosesTheKeyboard() {
        let setup = setUp()
        let canvas = setup.canvas
        canvas.isSpaceHeld = true
        #expect(canvas.hitTest(setup.onParent) === canvas)
        _ = canvas.resignFirstResponder()
        #expect(!canvas.isSpaceHeld)
        #expect(tab(hitAt: setup.onParent, in: setup) == setup.parent)
    }

    /// Maximized, a tab's page takes every click. The canvas keeps its camera behind it, so its
    /// hidden titles, drawings and handles, tabs taken as objects when it was zoomed out, or a
    /// drawing tool picked there must not take the page's clicks (or its right-click menu).
    @Test func aMaximizedPageTakesEveryClick() throws {
        let setup = setUp()
        let canvas = setup.canvas
        setup.store.camera = Camera(origin: CGPoint(x: -1500, y: -1200), zoom: 0.25)
        setup.store.selection = [setup.parent]
        canvas.layout()
        #expect(canvas.tabsAreObjects, "zoomed out, tabs are objects on the canvas")
        let childFrame = try #require(setup.store.node(setup.child)?.frame)
        let title = canvas.overlay.labelRect(for: setup.store.camera.toScreen(childFrame))
        let onTitle = NSPoint(x: title.midX, y: title.midY)
        #expect(canvas.nodeLabel(at: onTitle) == setup.child)
        let points = [onTitle] + stride(from: 40, to: 1560, by: 40).flatMap { x in stride(from: 80, to: 880, by: 40).map { NSPoint(x: x, y: $0) } }
        #expect(canvas.hitTest(canvas.convert(onTitle, to: setup.container)) === canvas, "on the canvas, the title takes it")

        setup.store.enterFocusMode(setup.parent, animated: false)
        canvas.layout()
        for point in points {
            #expect(tab(hitAt: canvas.convert(point, to: setup.container), in: setup) == setup.parent, "lost at \(point)")
        }
        setup.store.tool = .rectangle
        #expect(tab(hitAt: canvas.convert(onTitle, to: setup.container), in: setup) == setup.parent)
        setup.store.tool = .select

        setup.store.exitFocusMode(animated: false)
        canvas.layout()
        #expect(canvas.hitTest(canvas.convert(onTitle, to: setup.container)) === canvas, "back on the canvas, titles work again")
    }
}
