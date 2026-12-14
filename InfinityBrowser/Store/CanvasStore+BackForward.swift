import AppKit
import CanvasCore

/// Back and Forward, across pages and tabs. ‹ (⌘[, the mouse's back button, a tab's ‹ button) goes
/// back a page; at a tab's first page it goes back to the tab you were on before, the way closing a
/// tab opened from a link brings you back to the link in other browsers, except that here the tab
/// stays. Where you came from is the trail of tabs you went to (`tabTrail`); a tab you didn't come
/// to from anywhere goes back to the tab it was opened from.
extension CanvasStore {
    /// The tab Back and Forward act on: the one filling the window, or the selected or active one.
    var currentTab: UUID? { focusModeTabID ?? targetNodeID }

    /// Where Back goes once `id`'s page can't go back any further.
    func tabBefore(_ id: UUID) -> UUID? {
        if tabTrail.current == id, let previous = tabTrail.previous(existing: tabExists) { return previous }
        return document.index.parent(of: id)
    }

    /// Where Forward goes once `id`'s page can't go forward: back to the tab you went back from.
    func tabAfter(_ id: UUID) -> UUID? {
        guard tabTrail.current == id else { return nil }
        return tabTrail.next(existing: tabExists)
    }

    func goBack(from id: UUID? = nil) {
        guard let id = id ?? currentTab else { return NSSound.beep() }
        if let webView = webView(for: id), webView.canGoBack { webView.goBack(); return }
        if tabTrail.current == id, let previous = tabTrail.back(existing: tabExists) { return showVisited(previous) }
        guard let parent = document.index.parent(of: id) else { return NSSound.beep() }
        // Put in just before this tab, so Forward comes back to it.
        if tabTrail.current == id { tabTrail.back(to: parent) }
        showVisited(parent)
    }

    func goForward(from id: UUID? = nil) {
        guard let id = id ?? currentTab else { return NSSound.beep() }
        if let webView = webView(for: id), webView.canGoForward { webView.goForward(); return }
        guard tabTrail.current == id, let next = tabTrail.forward(existing: tabExists) else { return NSSound.beep() }
        showVisited(next)
    }

    /// Tabs you were on, most recent first (not the current one), for Find Tab.
    var recentTabs: [UUID] { tabTrail.recent(excluding: currentTab, existing: tabExists) }

    /// A tab Back or Forward went to: it fills the window in focus mode; on the canvas it is
    /// selected and brought into view, at the zoom you're at.
    private func showVisited(_ id: UUID) {
        if isInFocusMode { return switchFocusMode(to: id) }
        expandAncestors(of: id)
        selection = [id]
        activeNodeID = id
        canvas?.bringToFront(id)
        revealNode(id)
    }

    private func tabExists(_ id: UUID) -> Bool { node(id) != nil }
}
