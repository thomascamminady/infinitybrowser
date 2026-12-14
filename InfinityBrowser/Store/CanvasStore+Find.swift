import AppKit
import CanvasCore
import WebKit

/// The find-in-page bar.
struct FindBarState: Equatable {
    var tabID: UUID
    var query = ""
    /// Matches on the page, once counted.
    var count: Int?
    /// The selected match (1-based), 0 if unknown.
    var current = 0
    var notFound = false
    /// Bumped to put the cursor back in the field (⌘F while the bar is open).
    var focusRequest = 0
}

// MARK: - Find in page

extension CanvasStore {
    /// The tab find acts on: the focused tab in focus mode, otherwise the selected or active one.
    private var findTargetID: UUID? { focusModeTabID ?? targetNodeID }

    /// Opens the find bar for the current tab (or puts the cursor back in it), optionally with a query.
    func showFindBar(query: String? = nil) {
        guard let id = findTargetID, let node = node(id) else { NSSound.beep(); return }
        canvas?.nodeViews[id]?.loadIfNeeded(url: node.url)
        if var bar = findBar, bar.tabID == id {
            bar.focusRequest &+= 1
            if let query { bar.query = query }
            findBar = bar
        } else {
            findBar = FindBarState(tabID: id, query: query ?? lastFindQuery)
        }
        if findBar?.query.isEmpty == false { find(restart: true) }
    }

    /// Find Next / Previous: with the bar closed, searches again for the last query.
    func findNext(backwards: Bool) {
        if findBar != nil { find(backwards: backwards); return }
        guard !lastFindQuery.isEmpty else { showFindBar(); return }
        showFindBar()
    }

    func closeFindBar() {
        guard let bar = findBar else { return }
        findBar = nil
        if let webView = webView(for: bar.tabID) { webView.window?.makeFirstResponder(webView) }
    }

    /// Finds the next (or previous) match. `restart` searches again from the current match, for
    /// when the query changed while typing.
    func find(backwards: Bool = false, restart: Bool = false) {
        guard var bar = findBar else { return }
        if node(bar.tabID) == nil { findBar = nil; return }
        lastFindQuery = bar.query
        let query = bar.query
        guard let webView = webView(for: bar.tabID) else { return }
        guard !query.isEmpty else {
            bar.count = nil
            bar.current = 0
            bar.notFound = false
            findBar = bar
            webView.evaluateJavaScript("getSelection().removeAllRanges()", in: nil, in: .defaultClient)
            return
        }
        let search = {
            let configuration = WKFindConfiguration()
            configuration.backwards = backwards
            configuration.caseSensitive = false
            configuration.wraps = true
            webView.find(query, configuration: configuration) { [weak self] result in
                MainActor.assumeIsolated { self?.findDidFinish(query: query, found: result.matchFound, in: webView) }
            }
        }
        if restart {
            // Start from the current match so it stays put while the query grows.
            webView.callAsyncJavaScript("const s = getSelection(); if (s.rangeCount) s.collapseToStart();",
                                        arguments: [:], in: nil, in: .defaultClient) { _ in MainActor.assumeIsolated { search() } }
        } else {
            search()
        }
    }

    private func findDidFinish(query: String, found: Bool, in webView: WKWebView) {
        guard var bar = findBar, bar.query == query else { return }
        bar.notFound = !found
        if !found { bar.count = 0; bar.current = 0 }
        findBar = bar
        guard found else { return }
        webView.callAsyncJavaScript(Self.countMatchesScript, arguments: ["query": query], in: nil, in: .defaultClient) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, var bar = self.findBar, bar.query == query,
                      case let .success(value) = result, let numbers = value as? [NSNumber], numbers.count == 2 else { return }
                bar.count = numbers[0].intValue
                bar.current = numbers[1].intValue
                self.findBar = bar
            }
        }
    }

    /// A page finished loading: finish a find that was waiting for it.
    func pageDidFinishLoading(_ id: UUID) {
        if let bar = findBar, bar.tabID == id, !bar.query.isEmpty { find(restart: true) }
    }

    /// Counts matches in the page's text and which one the selection is on.
    private static let countMatchesScript = """
    const q = query.toLocaleLowerCase();
    const root = document.body || document.documentElement;
    if (!q || !root) return [0, 0];
    const sel = getSelection();
    const at = sel.rangeCount ? sel.getRangeAt(0) : null;
    const skip = /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE)$/;
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: n => skip.test(n.parentNode.nodeName) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
    });
    let text = '', before = -1;
    for (let n; (n = walker.nextNode());) {
      if (at && before < 0 && n === at.startContainer) before = text.length + at.startOffset;
      text += n.data;
    }
    text = text.toLocaleLowerCase();
    let count = 0, current = 0;
    for (let i = text.indexOf(q); i !== -1; i = text.indexOf(q, i + q.length)) {
      count++;
      if (before >= 0 && i <= before) current = count;
    }
    return [count, current];
    """
}

// MARK: - Page text (for Find Tab)

extension CanvasStore {
    var pageTextURL: URL { storage.directory.appendingPathComponent("PageText.json") }

    /// Reads the saved page texts in the background.
    func loadPageText() {
        guard config.browser.indexPageText else { return }
        let url = pageTextURL
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? Data(contentsOf: url), let loaded = try? JSONDecoder().decode(PageTextIndex.self, from: data) else { return }
            Task { @MainActor [weak self] in self?.pageText.merge(loaded) }
        }
    }

    /// Remembers what a page says (called when a page finishes loading and before a tab sleeps).
    func recordPageText(_ id: UUID, url: String, text: String) {
        guard config.browser.indexPageText, node(id) != nil else { return }
        guard pageText.set(id, url: url, text: text, limit: config.browser.pageTextLimit) else { return }
        pageTextDirty = true
        pageTextSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.savePageText(synchronously: false) }
        pageTextSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func savePageText(synchronously: Bool) {
        guard pageTextDirty, config.browser.indexPageText, !isPrivateCanvas else { return }
        pageTextDirty = false
        pageTextSave?.cancel()
        // Keep closed tabs' text too, so a reopened tab is still findable.
        let closed = document.closedTabs.flatMap(\.nodes)
        pageText.prune(keeping: Set(document.nodes.map(\.id) + closed.map(\.id)))
        // Private tabs are searchable while open, but their text never reaches the disk.
        var saved = pageText
        let hidden = document.privateTabIDs.union(closed.filter(\.isPrivate).map(\.id))
        if !hidden.isEmpty { saved.prune(keeping: Set(document.nodes.map(\.id) + closed.map(\.id)).subtracting(hidden)) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        writeFile(data, to: pageTextURL, synchronously: synchronously)
    }

    /// Turning `browser.indexPageText` off deletes what was kept.
    func forgetPageText() {
        pageText = PageTextIndex()
        pageTextDirty = false
        pageTextSave?.cancel()
        removeFile(pageTextURL)
    }
}
