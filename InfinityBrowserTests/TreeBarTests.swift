import AppKit
import SwiftUI
import CanvasCore
import Testing
@testable import InfinityBrowser

/// The canvas's trees at the bottom of the canvas: which one you're in, and getting to one.
@MainActor
@Suite struct TreeBarTests {
    /// Two trees: root → child far to the right, and a lone tab below.
    private func twoTrees() -> (CanvasStore, root: UUID, child: UUID, lone: UUID) {
        let store = makeStore(config: #"{ "focusMode": { "animationDuration": 0, "peekSeconds": 0 }, "spawn": { "animate": false, "autoLayout": "off" } }"#)
        store.viewSize = CGSize(width: 1400, height: 900)
        let size = CGSize(width: 800, height: 600)
        let root = store.addNode(url: "https://root.example", frame: CGRect(origin: .zero, size: size))
        let child = store.addNode(url: "https://child.example", frame: CGRect(origin: CGPoint(x: 3000, y: 0), size: size))
        let lone = store.addNode(url: "https://lone.example", frame: CGRect(origin: CGPoint(x: 0, y: 2000), size: size))
        store.connect(child, to: root)
        store.selection = []
        store.activeNodeID = nil
        return (store, root, child, lone)
    }

    @Test func listsTheTreesInTheOrderTheyWereStarted() {
        let (store, root, _, lone) = twoTrees()
        #expect(store.trees.map(\.id) == [root, lone])
        #expect(store.trees.map(\.tabCount) == [2, 1])
    }

    @Test func theTreeYoureInIsTheOneOfTheTabYoureOn() {
        let (store, root, child, lone) = twoTrees()
        #expect(store.currentTree == nil, "on the bare canvas, none")
        store.selection = [child]
        #expect(store.currentTree == root)
        store.selection = []
        store.activeNodeID = lone
        #expect(store.currentTree == lone, "without a selection, the tab last used")
    }

    @Test func zoomToTreeShowsAllOfIt() {
        let (store, root, child, lone) = twoTrees()
        store.zoomToTree(root)
        let visible = store.camera.toWorld(CGRect(origin: .zero, size: store.viewSize))
        for id in [root, child] {
            let frame = store.node(id)!.frame
            #expect(visible.contains(frame), "\(frame) is on screen")
        }
        #expect(!visible.contains(store.node(lone)!.frame), "and only it, as far as it can")
    }

    @Test func zoomToTreeLeavesFocusMode() {
        let (store, root, child, _) = twoTrees()
        store.enterFocusMode(child)
        #expect(store.isInFocusMode)
        store.zoomToTree(root)
        #expect(!store.isInFocusMode)
    }

    @Test func aCollapsedBranchIsLeftOut() {
        let (store, root, child, _) = twoTrees()
        store.toggleCollapsed(root)
        store.zoomToTree(root)
        let visible = store.camera.toWorld(CGRect(origin: .zero, size: store.viewSize))
        #expect(visible.contains(store.node(root)!.frame))
        #expect(!visible.contains(store.node(child)!.frame), "the hidden child doesn't widen the view")
    }

    /// The bar's width, laid out in a wide window.
    private func renderedWidth(_ store: CanvasStore) -> CGFloat? {
        let renderer = ImageRenderer(content: TreeBar(store: store))
        renderer.proposedSize = ProposedViewSize(width: 1600, height: nil)
        return renderer.nsImage?.size.width
    }

    @Test func aFewTreesTakeOnlyTheRoomTheyNeed() throws {
        let (store, _, _, _) = twoTrees()
        let width = try #require(renderedWidth(store))
        #expect(width > 100 && width < 500, "hugs its two chips, got \(width)")
    }

    @Test func manyTreesScrollInsideAFixedWidth() throws {
        let (store, _, _, _) = twoTrees()
        for i in 0..<40 {
            store.addNode(url: "https://site\(i).example", frame: CGRect(x: 0, y: 3000 + CGFloat(i) * 900, width: 800, height: 600))
        }
        let width = try #require(renderedWidth(store))
        #expect(width <= 740, "capped instead of running off the window, got \(width)")
    }

    @Test func oneTreeShowsNoBar() {
        let store = makeStore()
        store.addNode(url: "https://only.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let width = renderedWidth(store) ?? 0
        #expect(width < 1, "nothing to go between, got \(width)")
    }

    @Test func theBarCanBeTurnedOff() {
        #expect(AppConfig.default.appearance.showTreeBar)
        #expect(ConfigTemplate.docs["appearance.showTreeBar"] != nil)
    }
}
