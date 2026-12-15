import AppKit
import CanvasCore

/// Focus mode: one tab fills the window at 100%, like a tab in any other browser. Reading stays
/// undisturbed; the canvas comes back when asked for (⇧⌘\, pinch in, double-click the header)
/// or, briefly, when a page opens a new tab (`focusMode.newTabs`).
extension CanvasStore {
    var isInFocusMode: Bool { focusModeTabID != nil }

    /// Fills the window with `id` (or the active tab).
    func enterFocusMode(_ id: UUID? = nil, animated: Bool = true) {
        cancelPeek()
        guard let id = id ?? targetNodeID ?? mostVisibleNodeID, node(id) != nil else { NSSound.beep(); return }
        if focusModeTabID != nil { return switchFocusMode(to: id) }
        expandAncestors(of: id)
        preFocusCamera = camera
        tool = .select
        selection = [id]
        activeNodeID = id
        canvas?.bringToFront(id)
        focusModeTabID = id
        rememberInTree(id)
        canvas?.focusModeDidChange(from: nil, to: id, exitCamera: nil, animated: animated)
        announce("Focus mode: \(node(id)?.displayName ?? "tab")")
        scheduleSave()
    }

    /// Double-clicking a tab, anywhere the canvas sees it (its header, its title, or the tab itself
    /// while zoomed out), fills the window with it, like double-clicking a Mac window's title bar,
    /// and does the reverse in focus mode. `focusMode.doubleClickHeader: false` zooms to it instead.
    func doubleClickTab(_ id: UUID) {
        if isInFocusMode {
            exitFocusMode()
        } else if config.focusMode.doubleClickHeader {
            enterFocusMode(id)
        } else {
            focusNode(id)
        }
    }

    /// Back to the canvas, which shows the tab in its surroundings (or `camera`).
    func exitFocusMode(to camera: Camera? = nil, animated: Bool = true) {
        cancelPeek()
        guard let id = focusModeTabID else { return }
        let target = camera ?? exitCamera(for: id)
        focusModeTabID = nil
        preFocusCamera = nil
        focusBarHighlight = nil
        if let canvas {
            canvas.focusModeDidChange(from: id, to: nil, exitCamera: target, animated: animated)
        } else {
            self.camera = target
        }
        announce("Canvas")
        scheduleSave()
    }

    func toggleFocusMode() {
        if isInFocusMode { exitFocusMode() } else { enterFocusMode() }
    }

    /// Shows another tab in focus mode (tree bar, ⌃Tab, the tab switcher).
    func switchFocusMode(to id: UUID) {
        cancelPeek()
        guard let old = focusModeTabID, old != id, node(id) != nil else { return }
        expandAncestors(of: id)
        selection = [id]
        activeNodeID = id
        focusModeTabID = id
        rememberInTree(id)
        if focusBarHighlight == id { focusBarHighlight = nil }
        canvas?.focusModeSwitched(from: old, to: id)
        announce(node(id)?.displayName ?? "Tab")
        scheduleSave()
    }

    /// A tab was opened while in focus mode; `focusMode.newTabs` / `backgroundTabs` decide what happens.
    func focusModeOpened(_ id: UUID, parent: UUID?, background: Bool) {
        let fm = config.focusMode
        switch background ? fm.backgroundTabs : fm.newTabs {
        case .stay:
            focusBarHighlight = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                if self?.focusBarHighlight == id { self?.focusBarHighlight = nil }
            }
        case .follow:
            switchFocusMode(to: id)
        case .canvas:
            exitFocusMode(to: cameraShowing(id, parent: parent))
            selection = [id]
            activeNodeID = id
        case .peek:
            // Leaving focus mode later should go back to where the user was, not to the peek.
            let original = preFocusCamera
            exitFocusMode(to: cameraShowing(id, parent: parent))
            selection = [id]
            activeNodeID = id
            // Long enough to see the tab grow out of its parent, then into the new tab.
            let reduce = canvas?.reduceMotion ?? false
            let delay = reduce ? 0.15 : fm.animationDuration + max(fm.peekSeconds, config.spawn.animate ? config.spawn.animationDuration : 0)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.focusModeTabID == nil, self.node(id) != nil else { return }
                self.pendingPeek = nil
                self.enterFocusMode(id)
                if let original { self.preFocusCamera = original }
            }
            pendingPeek = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// Stops a peek from returning to focus mode (the user started doing something on the canvas).
    func cancelPeek() {
        pendingPeek?.cancel()
        pendingPeek = nil
    }

    // MARK: Trees

    /// The canvas's trees for the focus bar, in the order they were started, each named after its
    /// first tab and drawn in its color.
    var trees: [TreeSummary] {
        let structure = structure
        var counts: [UUID: Int] = [:]
        var unread: [UUID: Int] = [:]
        for node in document.nodes {
            let root = structure.rootByID[node.id] ?? node.id
            counts[root, default: 0] += 1
            if node.isUnread { unread[root, default: 0] += 1 }
        }
        return document.rootsInOrder.map { root in
            TreeSummary(id: root.id, name: root.displayName, color: root.color ?? structure.colors[root.id], tabCount: counts[root.id] ?? 1,
                        unreadCount: unread[root.id] ?? 0)
        }
    }

    /// The tree a tab belongs to (its first tab).
    func treeRoot(of id: UUID) -> UUID? {
        guard node(id) != nil else { return nil }
        return structure.rootByID[id] ?? id
    }

    /// Clicking a tree in the focus bar (or ⌃⌘← / ⌃⌘→): back to the tab last shown in that tree,
    /// or its first tab. In focus mode it fills the window; on the canvas the camera goes there.
    func showTree(_ root: UUID) {
        let remembered = lastTabInTree[root].flatMap { treeRoot(of: $0) == root ? $0 : nil }
        let target = remembered ?? root
        if isInFocusMode {
            switchFocusMode(to: target)
        } else {
            selection = [target]
            activeNodeID = target
            focusNode(target)
            rememberInTree(target)
        }
    }

    /// The whole tree on screen (its open branches), leaving focus mode for it.
    func zoomToTree(_ root: UUID) {
        let visible = structure.visibleIDs
        let ids = [root] + document.index.descendants(of: root)
        guard let bounds = ids.filter({ visible.contains($0) }).compactMap({ node($0)?.frame }).unionRect else { return }
        let camera = fittingCamera(bounds)
        if isInFocusMode { return exitFocusMode(to: camera) }
        setCamera(camera, animated: true)
    }

    /// The tree of the tab you're on: the one in focus mode, else the selected or active tab.
    var currentTree: UUID? { currentTab.flatMap(treeRoot(of:)) }

    /// Tab ▸ Go to Next Tree / Previous Tree, wrapping around.
    func goToTree(offset: Int) {
        let trees = trees
        guard !trees.isEmpty else { return }
        let current = (focusModeTabID ?? targetNodeID).flatMap(treeRoot(of:))
        guard let index = current.flatMap({ root in trees.firstIndex { $0.id == root } }) else {
            return showTree(trees[offset >= 0 ? 0 : trees.count - 1].id)
        }
        guard trees.count > 1 else { return NSSound.beep() }
        showTree(trees[((index + offset) % trees.count + trees.count) % trees.count].id)
    }

    func rememberInTree(_ id: UUID) {
        if let root = treeRoot(of: id) { lastTabInTree[root] = id }
    }

    /// The focused tab's ancestors (root first), and its children, for the tree bar.
    var focusPath: (ancestors: [BrowserNode], current: BrowserNode, children: [BrowserNode])? {
        guard let id = focusModeTabID, let current = node(id) else { return nil }
        let ancestors = document.ancestors(of: id).reversed().compactMap { node($0) }
        return (ancestors, current, document.index.children(of: id))
    }

    // MARK: Helpers

    /// The tab covering most of the window, for commands when nothing is selected.
    var mostVisibleNodeID: UUID? {
        guard viewSize.width > 0 else { return document.nodes.first?.id }
        let visible = camera.visibleWorldRect(viewSize: viewSize)
        let shown = structure.visibleIDs
        return document.nodes.filter { shown.contains($0.id) }.max { a, b in
            let ra = visible.intersection(a.frame), rb = visible.intersection(b.frame)
            return (ra.isNull ? 0 : ra.width * ra.height) < (rb.isNull ? 0 : rb.width * rb.height)
        }.flatMap { n in visible.intersects(n.frame) ? n.id : nil }
    }

    /// Where the camera goes when leaving focus mode: back where it was if the tab is in view
    /// there, otherwise centered on the tab with some of its surroundings.
    func exitCamera(for id: UUID) -> Camera {
        guard let node = node(id), viewSize.width > 0 else { return preFocusCamera ?? camera }
        if let previous = preFocusCamera {
            let visible = previous.visibleWorldRect(viewSize: viewSize)
            let overlap = visible.intersection(node.frame)
            if !overlap.isNull, overlap.width * overlap.height > 0.5 * node.frame.width * node.frame.height { return previous }
        }
        return fittingCamera(node.frame, padding: max(80, min(viewSize.width, viewSize.height) * 0.14),
                             maxZoom: config.camera.focusMaxZoom)
    }

    /// A camera showing a new tab next to the tab it came from.
    func cameraShowing(_ id: UUID, parent: UUID?) -> Camera {
        let frames = [id, parent].compactMap { $0 }.compactMap { node($0)?.frame }
        guard let union = frames.unionRect, viewSize.width > 0 else { return camera }
        return fittingCamera(union, padding: max(70, min(viewSize.width, viewSize.height) * 0.1), maxZoom: 0.9)
    }

    func expandAncestors(of id: UUID) {
        let collapsed = document.ancestors(of: id).filter { node($0)?.isCollapsed == true }
        guard !collapsed.isEmpty else { return }
        perform("Expand") { doc in
            for ancestor in collapsed { if let i = doc.nodeIndex(ancestor) { doc.nodes[i].isCollapsed = false } }
        }
    }

    private func announce(_ text: String) {
        guard let window = canvas?.window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}
