import AppKit
import CanvasCore

/// Tabs opened in the background are unread until they become the tab you're on: a dot on their
/// title, their chip and in ⌘K, a count on their tree's chip, and arrows at the window's edge
/// pointing to the ones of your tree that are off screen. Tab ▸ Go to Next Unread Tab reads them
/// in order; Mark as Unread keeps one for later, like a message in Mail.
extension CanvasStore {
    /// Not undoable: reading is not an edit (undo keeps it too, see `keepReadState`).
    func setUnread(_ unread: Bool, _ ids: some Sequence<UUID>) {
        var changed = false
        for id in ids {
            guard let i = document.nodeIndex(id), document.nodes[i].isUnread != unread else { continue }
            document.nodes[i].isUnread = unread
            changed = true
        }
        guard changed else { return }
        canvas?.setNeedsRedraw()
        scheduleSave()
    }

    /// The selected tabs, else the tab you're on.
    private var markTargets: [UUID] {
        let selected = selectedNodeIDs
        return selected.isEmpty ? currentTab.map { [$0] } ?? [] : selected
    }

    var canMarkUnread: Bool { markTargets.contains { node($0)?.isUnread == false } }

    /// Tab ▸ Mark as Unread. The tab you're on stays unread until you come back to it.
    func markAsUnread() { setUnread(true, markTargets) }

    /// A tree chip's Mark All as Read.
    func markTreeRead(_ root: UUID) { setUnread(false, [root] + document.index.descendants(of: root)) }

    var hasUnread: Bool { document.nodes.contains(where: \.isUnread) }

    /// Tab ▸ Go to Next Unread Tab: the pages opened from the one you're on first, then on through
    /// the trees (see `CanvasDocument.nextUnread`).
    func goToNextUnread() {
        guard let id = document.nextUnread(after: currentTab) else { return NSSound.beep() }
        jumpToTab(id)
    }

    /// Unread tabs of the tree you're on that are not on screen, for the arrows at the window's edge.
    func offScreenUnread(in visible: CGRect) -> [BrowserNode] {
        guard let root = currentTree else { return [] }
        let shown = structure.visibleIDs
        let tree = Set([root] + document.index.descendants(of: root))
        return document.nodes.filter { node in
            node.isUnread && tree.contains(node.id) && shown.contains(node.id) && !visible.intersects(camera.toScreen(node.frame))
        }
    }
}
