import AppKit
import CanvasCore
import Testing
@testable import InfinityBrowser

/// A tab that hasn't drawn its page shows its site and title, not an empty white box.
@MainActor
@Suite struct TabPlaceholderTests {
    @Test func namesTheSiteAsPeopleSayIt() {
        #expect(TabPlaceholder.site(of: "https://www.bbc.co.uk/news") == "bbc.co.uk")
        #expect(TabPlaceholder.site(of: "https://en.wikipedia.org/wiki/Tree") == "en.wikipedia.org")
        #expect(TabPlaceholder.site(of: "") == nil)
        #expect(TabPlaceholder.siteName(of: "https://en.wikipedia.org/wiki/Tree") == "wikipedia")
        #expect(TabPlaceholder.siteName(of: "https://www.bbc.co.uk/news") == "bbc")
        #expect(TabPlaceholder.siteName(of: "http://localhost:8080") == "localhost")
        #expect(TabPlaceholder.initial(of: "https://en.wikipedia.org/wiki/Tree", title: "Tree") == "W")
    }

    @Test func dropsTheSiteFromTheTitleWhenItIsShownAnyway() {
        let wiki = "https://en.wikipedia.org/wiki/Binary_tree"
        #expect(TabPlaceholder.displayTitle("Binary tree - Wikipedia", url: wiki) == "Binary tree")
        #expect(TabPlaceholder.displayTitle("Live updates | The Guardian", url: "https://www.theguardian.com/x") == "Live updates")
        #expect(TabPlaceholder.displayTitle("Rust - Cargo", url: wiki) == "Rust - Cargo", "another site's name stays")
        #expect(TabPlaceholder.displayTitle("Wikipedia", url: wiki) == "Wikipedia", "a title that is only the site stays")
        #expect(TabPlaceholder.displayTitle("  ", url: wiki) == "en.wikipedia.org")
        #expect(TabPlaceholder.displayTitle("", url: "") == "New Tab")
    }

    @Test func aSiteKeepsItsColor() {
        #expect(TabPlaceholder.color(for: "wikipedia") == TabPlaceholder.color(for: "Wikipedia"))
    }

    @Test func drawsAtItsSize() throws {
        let image = TabPlaceholder.image(.init(title: "Binary tree - Wikipedia", url: "https://en.wikipedia.org/wiki/Binary_tree",
                                               tint: nil, isDark: true))
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        #expect(rep.pixelsWide == Int(TabPlaceholder.size.width))
        #expect(rep.pixelsHigh == Int(TabPlaceholder.size.height))
    }

    /// One tab zoomed far out, too far for it to load.
    private func overview() throws -> (CanvasStore, NodeView) {
        let store = makeStore(config: #"{ "spawn": { "autoLayout": "off", "animate": false } }"#)
        let id = store.addNode(url: "https://en.wikipedia.org/wiki/Tree", frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        store.updateNodeMetadata(id, url: nil, title: "Tree - Wikipedia")
        store.camera = Camera(origin: .zero, zoom: 0.1)
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let canvas = CanvasView(store: store)
        canvas.frame = container.bounds
        container.addSubview(canvas)
        canvas.syncNodes()
        canvas.layout()
        return (store, try #require(canvas.nodeViews[id]))
    }

    @Test func anUnloadedTabShowsItsSiteAndTitle() throws {
        let (_, view) = try overview()
        #expect(!view.hasStartedLoading)
        let placeholder = try #require(view.placeholderView)
        #expect(placeholder.image != nil)
        #expect(placeholder.frame == view.webView.frame, "it covers the page, not the header")
    }

    @Test func itGoesOnceThePageIsOnScreen() throws {
        let (_, view) = try overview()
        view.webView(view.webView, didCommit: nil)
        #expect(view.placeholderView == nil)
        view.updateIdentity(label: "Later", color: nil, title: "Tree")
        #expect(view.placeholderView == nil, "and doesn't come back when the tab is renamed")
    }

    @Test func aFewAreDrawnPerFrame() throws {
        let (_, view) = try overview()
        let canvas = try #require(view.canvas)
        Thread.sleep(forTimeInterval: 0.02) // a new frame
        let allowed = (0..<CanvasView.placeholdersPerFrame + 3).map { _ in canvas.mayDrawPlaceholder() }
        #expect(allowed.filter { $0 }.count == CanvasView.placeholdersPerFrame)
        Thread.sleep(forTimeInterval: 0.02)
        #expect(canvas.mayDrawPlaceholder(), "and more on the next frame")
    }

    /// An overview of many tabs that haven't loaded: every one gets its placeholder, over a few frames.
    @Test func aCrowdedOverviewEndsUpFullyDrawn() throws {
        let store = makeStore(config: #"{ "spawn": { "autoLayout": "off", "animate": false } }"#)
        for i in 0..<40 {
            let id = store.addNode(url: "https://site\(i).example", frame: CGRect(x: CGFloat(i % 8) * 1300, y: CGFloat(i / 8) * 900, width: 1200, height: 800))
            store.updateNodeMetadata(id, url: nil, title: "Page \(i)")
        }
        store.camera = Camera(origin: .zero, zoom: 0.1)
        let canvas = CanvasView(store: store)
        canvas.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        canvas.syncNodes()
        for _ in 0..<100 where canvas.nodeViews.values.contains(where: { $0.placeholderPending || $0.placeholderView?.image == nil }) {
            Thread.sleep(forTimeInterval: 0.01)
            canvas.layoutNodeViews()
        }
        #expect(canvas.nodeViews.count == 40)
        #expect(canvas.nodeViews.values.allSatisfy { $0.placeholderView?.image != nil && !$0.placeholderPending })
    }

    @Test func itFollowsTheTitle() throws {
        let (store, view) = try overview()
        let before = try #require(view.placeholderView?.image)
        store.updateNodeMetadata(view.nodeID, url: nil, title: "Trees in general")
        view.updateIdentity(label: nil, color: nil, title: "Trees in general")
        #expect(view.placeholderView?.image !== before)
    }
}
