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
        let index = document.index
        var result: [BrowserNode] = []
        var visited = Set<UUID>()
        func visit(_ nodes: [BrowserNode]) {
            for child in nodes where visited.insert(child.id).inserted {
                result.append(child)
                if !child.isCollapsed { visit(index.children(of: child.id)) }
            }
        }
        visit(index.roots)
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
    /// Tabs matching every word of `query` in their title, address, label or group names first,
    /// then tabs whose page text matches, with a snippet. Visible tabs in tree order, then hidden ones.
    func searchTabs(_ query: String) -> [(node: BrowserNode, match: TabSearch.Match)] {
        let visible = structure.visibleIDs
        let tabs = tabsInTreeOrder + document.nodes.filter { !visible.contains($0.id) }
        let groups = groupIndex
        let candidates = tabs.map { node in
            let groupTitles = groups.ancestors(of: node.id).compactMap { groups.byID[$0]?.title }
            return TabSearch.Candidate(id: node.id, metadata: ([node.title, node.url, node.label ?? ""] + groupTitles).joined(separator: " "))
        }
        let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let text = config.browser.indexPageText ? pageText : nil
        return TabSearch.search(candidates, query: query, pageText: text).compactMap { match in
            byID[match.id].map { ($0, match) }
        }
    }

    /// Opens a Find Tab result; a tab found by its page text also opens find in page for the words.
    func openSearchResult(_ match: TabSearch.Match) {
        jumpToTab(match.id)
        if let term = match.pageTerms.max(by: { $0.count < $1.count }) {
            findBar = nil
            showFindBar(query: term)
        }
    }

    /// Reveals a tab even if it is hidden inside a collapsed subtree, then focuses it.
    /// "Switch to Tab" from an address field: like Safari, a blank tab you switch away from closes.
    func switchToTab(_ id: UUID, from editing: UUID?) {
        if let editing, editing != id, let node = node(editing), node.url.isEmpty || node.url == "about:blank",
           !document.hasChildren(editing) {
            closeNodes([editing])
        }
        jumpToTab(id)
    }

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

    /// Window ▸ Move Tab to New Window: the selected tabs (or the target tab) and every tab below
    /// them move to a new window, keeping their places, links and back/forward history.
    /// Drawings and groups stay where they are.
    func moveToNewWindow(_ ids: [UUID]? = nil) {
        let picked = ids ?? (selectedNodeIDs.isEmpty ? [targetNodeID].compactMap(\.self) : selectedNodeIDs)
        guard !picked.isEmpty, let browser else { return }
        let moving = tabsToMove(picked)
        canvas?.saveTabStates(for: moving, synchronously: true)
        var states: [UUID: Data] = [:]
        for id in moving { if let data = tabStates.read(id) { states[id] = data } }
        browser.newWindow(with: documentForMoving(moving, active: picked[0]), tabStates: states)
        closeNodes(moving, remember: false)
    }

    /// The tabs and everything below them.
    func tabsToMove(_ picked: [UUID]) -> Set<UUID> {
        let index = document.index
        var moving = Set(picked.filter { node($0) != nil })
        for id in moving { moving.formUnion(index.descendants(of: id)) }
        return moving
    }

    /// A canvas with just these tabs; links to tabs left behind are dropped.
    func documentForMoving(_ moving: Set<UUID>, active: UUID) -> CanvasDocument {
        var nodes = document.nodes.filter { moving.contains($0.id) }
        for i in nodes.indices {
            if let parent = nodes[i].parentID, !moving.contains(parent) { nodes[i].parentID = nil }
        }
        var moved = CanvasDocument(nodes: nodes)
        moved.activeNodeID = activeNodeID.flatMap { moving.contains($0) ? $0 : nil } ?? active
        return moved
    }
}
