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
        expandAncestors(of: id)
        focusNode(id)
    }

    /// A link opened from a page as a child tab (⌘-click, middle-click). A link the page already
    /// opened goes back to that tab instead of making a copy: behind you it is unread again (its
    /// dot, its tree's count, an arrow if it's off screen, its chip lit in focus mode); in front
    /// you go to it, the same way a new tab would show.
    @discardableResult
    func openLink(from parentID: UUID, url: String, focus: SpawnFocus) -> UUID? {
        guard config.spawn.reuseOpenLinks, let existing = document.openedChild(of: parentID, url: url) else {
            return openChild(of: parentID, url: url, focus: focus)
        }
        expandAncestors(of: existing)
        if focus == .background, existing != currentTab { setUnread(true, [existing]) }
        if focusModeTabID != nil {
            focusModeOpened(existing, parent: parentID, background: focus == .background)
            return existing
        }
        switch focus {
        case .background:
            break
        case .reveal:
            selection = [existing]
            activeNodeID = existing
            revealNode(existing)
        case .focus:
            focusNode(existing)
        }
        return existing
    }

    enum CanvasTarget: Equatable {
        case newCanvas, newPrivateCanvas
        case canvas(String)
    }

    /// Tab ▸ Move to Canvas: the selected tabs (or the target tab) and every tab below them move to
    /// a new or another open canvas, keeping their links and back/forward history (and their places,
    /// in a new canvas). Drawings and groups stay where they are. Tabs moved into a private canvas
    /// become private; private tabs stay private wherever they go.
    func moveTabs(_ ids: [UUID]? = nil, to target: CanvasTarget) {
        let picked = ids ?? (selectedNodeIDs.isEmpty ? [targetNodeID].compactMap(\.self) : selectedNodeIDs)
        guard !picked.isEmpty, let browser, target != .canvas(canvasID) else { return }
        let moving = tabsToMove(picked)
        canvas?.saveTabStates(for: moving, synchronously: true)
        var states: [UUID: Data] = [:]
        for id in moving { if let data = tabState(for: id) { states[id] = data } }
        let moved = documentForMoving(moving, active: picked[0])
        switch target {
        case .newCanvas: guard browser.newCanvas(with: moved, tabStates: states) != nil else { return }
        case .newPrivateCanvas: browser.newCanvas(with: moved, tabStates: states, isPrivate: true)
        case let .canvas(id): browser.move(moved, tabStates: states, into: id)
        }
        closeNodes(moving, remember: false)
    }

    /// Tabs moved in from another canvas land to the right of everything here, selected and in view.
    func receive(_ moved: CanvasDocument, tabStates states: [UUID: Data]) {
        guard let bounds = moved.nodes.map(\.frame).unionRect else { return }
        let here = document.nodes.map(\.frame).unionRect
        let origin = here.map { CGPoint(x: $0.maxX + config.layout.treeGap, y: $0.minY) } ?? bounds.origin
        let offset = CGPoint(x: origin.x - bounds.minX, y: origin.y - bounds.minY)
        let nodes = moved.nodes.map { node in
            var node = node
            node.frame = node.frame.translated(by: offset)
            if isPrivateCanvas { node.isPrivate = true }
            return node
        }
        let drawings = moved.annotations.map { drawing in
            var drawing = drawing
            drawing.translate(by: offset)
            return drawing
        }
        perform("Move Tabs Here") { doc in
            doc.nodes.append(contentsOf: nodes)
            doc.annotations.append(contentsOf: drawings)
        }
        for (id, data) in states { writeTabState(data, for: id, synchronously: true) }
        let ids = Set(nodes.map(\.id))
        if isInFocusMode { exitFocusMode(animated: false) }
        selection = ids
        restoreActiveTab(moved.activeNodeID.flatMap { ids.contains($0) ? $0 : nil } ?? nodes.first?.id)
        // Shown next time this canvas is on screen (now, if it is in front of another window).
        if let landed = nodes.map(\.frame).unionRect {
            whenOnScreen { [weak self] in
                guard let self else { return }
                setCamera(fittingCamera(landed), animated: canvas?.window?.isVisible == true)
            }
        }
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
        // Their drawings go along. An arrow to a tab that stays now belongs to the one that moves.
        var drawings = document.drawings(on: moving)
        for i in drawings.indices { drawings[i].keepAttachments(to: moving) }
        var moved = CanvasDocument(nodes: nodes, annotations: drawings)
        moved.activeNodeID = activeNodeID.flatMap { moving.contains($0) ? $0 : nil } ?? active
        return moved
    }
}
