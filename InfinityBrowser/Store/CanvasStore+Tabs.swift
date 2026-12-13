import AppKit
import CanvasCore
import WebKit

extension CanvasStore {
    func webView(for id: UUID?) -> WKWebView? {
        guard let id else { return nil }
        return canvas?.nodeViews[id]?.webView
    }

    /// Visible tabs in depth-first tree order (roots top-to-bottom, children top-to-bottom).
    var tabsInTreeOrder: [BrowserNode] {
        var result: [BrowserNode] = []
        func visit(_ parent: UUID?) {
            for child in document.children(of: parent) {
                result.append(child)
                if !child.isCollapsed { visit(child.id) }
            }
        }
        visit(nil)
        return result
    }

    /// Moves focus to the next or previous tab in tree order.
    func cycleTabs(forward: Bool) {
        let tabs = tabsInTreeOrder
        guard !tabs.isEmpty else { return }
        let current = targetNodeID.flatMap { id in tabs.firstIndex { $0.id == id } }
        let next: Int = if let current {
            (current + (forward ? 1 : -1) + tabs.count) % tabs.count
        } else {
            forward ? 0 : tabs.count - 1
        }
        focusNode(tabs[next].id)
    }

    /// Tabs whose title or address matches `query`, for the quick switcher.
    func searchTabs(_ query: String) -> [BrowserNode] {
        let tabs = tabsInTreeOrder + document.nodes.filter { !document.isNodeVisible($0.id) }
        let terms = query.lowercased().split(separator: " ")
        guard !terms.isEmpty else { return tabs }
        return tabs.filter { node in
            let haystack = (node.title + " " + node.url).lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    /// Reveals a tab even if it is hidden inside a collapsed subtree, then focuses it.
    func jumpToTab(_ id: UUID) {
        let collapsedAncestors = document.ancestors(of: id).filter { node($0)?.isCollapsed == true }
        if !collapsedAncestors.isEmpty {
            perform("Expand") { doc in
                for ancestor in collapsedAncestors {
                    if let i = doc.nodeIndex(ancestor) { doc.nodes[i].isCollapsed = false }
                }
            }
        }
        focusNode(id)
    }
}
