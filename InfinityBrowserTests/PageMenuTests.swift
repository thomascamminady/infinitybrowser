import AppKit
import CanvasCore
import Testing
import WebKit
@testable import InfinityBrowser

/// The page's right-click menu: a link chosen there opens the way ⌘-click opens it.
@MainActor
@Suite struct PageMenuTests {
    /// Stands in for WebKit's own menu action.
    final class Recorder: NSObject {
        var fired = 0
        @objc func fire(_ sender: Any?) { fired += 1 }
    }

    private func webKitMenu(_ recorder: Recorder) -> NSMenu {
        let menu = NSMenu()
        for (id, title) in [("WKMenuItemIdentifierOpenLinkInNewWindow", "Open Link in New Window"),
                            ("WKMenuItemIdentifierDownloadLinkedFile", "Download Linked File"),
                            ("WKMenuItemIdentifierOpenImageInNewWindow", "Open Image in New Window")] {
            let item = NSMenuItem(title: title, action: #selector(Recorder.fire(_:)), keyEquivalent: "")
            item.target = recorder
            item.identifier = NSUserInterfaceItemIdentifier(id)
            menu.addItem(item)
        }
        return menu
    }

    @Test func theMenuSaysNewTabAndFlagsTheLinkOnTheWayToWebKit() throws {
        let recorder = Recorder()
        let menu = webKitMenu(recorder)
        let page = BrowserWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: WKWebViewConfiguration())
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        page.willOpenMenu(menu, with: event)
        #expect(menu.items.filter { !$0.isHidden }.map(\.title) == ["Open Link in New Tab", "Open Link in New Private Tab",
                                                                    "Open Link in New Canvas", "Download Linked File",
                                                                    "Open Image in New Tab"])
        let newTab = try #require(menu.items.first { $0.title == "Open Link in New Tab" && !$0.isHidden })
        NSApp.sendAction(try #require(newTab.action), to: newTab.target, from: newTab)
        #expect(recorder.fired == 1, "WebKit still opens the link")
        #expect(page.nextPopup == .newTab)
    }

    private func store() -> (CanvasStore, CanvasView, page: UUID) {
        let store = makeStore(config: #"{ "focusMode": { "animationDuration": 0, "peekSeconds": 0 }, "spawn": { "animate": false, "autoLayout": "off" } }"#)
        let page = store.addNode(url: "https://page.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        store.selection = [page]
        store.activeNodeID = page
        let canvas = CanvasView(store: store)
        canvas.frame = CGRect(x: 0, y: 0, width: 1400, height: 900)
        canvas.syncNodes()
        return (store, canvas, page)
    }

    @Test func openLinkInNewTabOpensBehindYou() throws {
        let (store, canvas, page) = store()
        let view = try #require(canvas.nodeViews[page])
        view.openFromMenu("https://a.example/x", in: .newTab)
        let child = try #require(store.document.nodes.first { $0.parentID == page })
        #expect(store.currentTab == page, "you stay on the page")
        #expect(child.isUnread)
        view.openFromMenu("https://a.example/x", in: .newTab)
        #expect(store.document.nodes.count == 2, "the same link again gives that tab back")
    }

    @Test func maximizedYouStayOnThePage() throws {
        let (store, canvas, page) = store()
        store.enterFocusMode(page, animated: false)
        try #require(canvas.nodeViews[page]).openFromMenu("https://a.example/x", in: .newTab)
        #expect(store.focusModeTabID == page)
        #expect(store.document.nodes.count == 2)
    }

    @Test func itFollowsTheCommandClickSetting() throws {
        let store = makeStore(config: #"{ "spawn": { "animate": false, "autoLayout": "off", "commandClick": "reveal" } }"#)
        let page = store.addNode(url: "https://page.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let canvas = CanvasView(store: store)
        canvas.frame = CGRect(x: 0, y: 0, width: 1400, height: 900)
        canvas.syncNodes()
        try #require(canvas.nodeViews[page]).openFromMenu("https://a.example/x", in: .newTab)
        #expect(store.currentTab != page, "set to reveal, you go to it")
    }
}
