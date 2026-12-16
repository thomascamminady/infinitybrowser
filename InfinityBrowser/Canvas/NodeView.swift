import AppKit
import CanvasCore
import WebKit

/// A browser tab on the canvas: a header plus a live `WKWebView`.
///
/// The view's bounds are always the tab's size in world units; its frame is the on-screen rect.
/// AppKit scales the content between the two, so the page lays out identically at every zoom level.
/// Zoomed far out, the page is swapped for a still image, which is much cheaper to draw.
@MainActor
final class NodeView: NSView {
    let nodeID: UUID
    weak var canvas: CanvasView?
    let header = NodeHeaderView()
    private(set) var webView: WKWebView
    private(set) var hasStartedLoading = false
    /// Unloaded to save memory: shows its last snapshot and reloads (with its history) when needed.
    private(set) var isHibernating = false
    /// When the tab was last on screen, for choosing which tabs to hibernate.
    var lastSeen = CACurrentMediaTime()
    /// History captured when hibernating, used on wake even before it reaches the disk.
    private var hibernatedState: Any?
    private var hibernating = false
    private(set) var favicon: NSImage?
    var zIndex = 0
    private var observations: [NSKeyValueObservation] = []
    private var contentSize: CGSize = .zero
    private var snapshotView: NSImageView?
    /// The site and title, shown until the page has drawn something (see TabPlaceholder).
    private(set) var placeholderView: NSImageView?
    private var placeholderContent: TabPlaceholder.Content?
    /// The page has drawn something worth showing instead of the placeholder.
    private var hasDrawnPage = false
    /// The placeholder is out of date and waits for its turn to be drawn (see `CanvasView.mayDrawPlaceholder`).
    private(set) var placeholderPending = false
    private var wantsSnapshot = false
    private var snapshotRequest = 0
    private(set) var isShowingSnapshot = false

    /// The configuration new tabs share (cookies, logins and cache come from the default data store).
    /// Private tabs pass the private session's data store instead.
    static func makeConfiguration(_ config: AppConfig, dataStore: WKWebsiteDataStore = .default()) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = config.browser.javaScriptEnabled
        configuration.applicationNameForUserAgent = config.browser.userAgentSuffix
        configuration.allowsAirPlayForMediaPlayback = true
        return configuration
    }

    override var isFlipped: Bool { true }

    private var config: AppConfig { canvas?.config ?? .default }

    init(node: BrowserNode, canvas: CanvasView, configuration: WKWebViewConfiguration, isPopup: Bool = false) {
        nodeID = node.id
        self.canvas = canvas
        webView = BrowserWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        wantsLayer = true
        autoresizesSubviews = false
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor

        configure(webView, pageZoom: node.pageZoom)
        header.nodeView = self
        header.isPrivate = canvas.store.isPrivate(node.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(node.displayTitle)
        setAccessibilityRoleDescription("tab")
        addSubview(webView)
        addSubview(header)
        applyConfig(canvas.config)
        // A web view created for a popup is loaded by WebKit itself.
        if isPopup { hasStartedLoading = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func configure(_ webView: WKWebView, pageZoom: CGFloat) {
        webView.allowsMagnification = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isInspectable = true
        webView.pageZoom = pageZoom
        webView.allowsBackForwardNavigationGestures = config.browser.allowsBackForwardSwipe
        self.webView = webView
        observeWebView()
    }

    // MARK: Hibernation

    /// Unloads the page to free its memory and web process. The last snapshot stays visible, and
    /// the page comes back with its back/forward history the next time it is needed.
    /// Tabs playing media, using the camera or microphone, or being edited are left alone.
    func hibernate() {
        guard hasStartedLoading, !isHibernating, !hibernating, webView.url != nil,
              webView.cameraCaptureState == .none, webView.microphoneCaptureState == .none,
              window?.firstResponder !== webView, !header.isEditing
        else { return }
        hibernating = true
        capturePageText()
        webView.requestMediaPlaybackState { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard state != .playing else { self.hibernating = false; return }
                let configuration = WKSnapshotConfiguration()
                configuration.snapshotWidth = NSNumber(value: Double(min(640, max(self.webView.bounds.width, 1) * 0.5)))
                configuration.afterScreenUpdates = false
                self.webView.takeSnapshot(with: configuration) { [weak self] image, _ in
                    MainActor.assumeIsolated { self?.finishHibernating(snapshot: image) }
                }
            }
        }
    }

    private func finishHibernating(snapshot: NSImage?) {
        hibernating = false
        guard hasStartedLoading, !isHibernating else { return }
        let state = webView.interactionState
        if let data = state as? Data { canvas?.store.writeTabState(data, for: nodeID) }
        if let snapshot { showSnapshot(snapshot) }
        let pageZoom = webView.pageZoom
        let frame = webView.frame
        teardown()
        let fresh = BrowserWebView(frame: frame, configuration: canvas?.configuration(forTab: nodeID) ?? Self.makeConfiguration(config))
        fresh.isHidden = snapshot != nil
        addSubview(fresh, positioned: .below, relativeTo: snapshotView ?? header)
        configure(fresh, pageZoom: pageZoom)
        hibernatedState = state
        hasStartedLoading = false
        isHibernating = true
        // Without a snapshot, an asleep tab shows its site and title rather than nothing.
        hasDrawnPage = false
        refreshPlaceholder()
        canvas?.overlay.needsDisplay = true
    }

    /// Filling the window in focus mode: square corners, no border, and a header that acts like a toolbar.
    var isFocusModeView = false {
        didSet {
            guard isFocusModeView != oldValue else { return }
            layer?.cornerRadius = isFocusModeView ? 0 : config.tabs.cornerRadius
            layer?.borderWidth = isFocusModeView ? 0 : 1
            header.isFocusMode = isFocusModeView
        }
    }

    /// A tab still fading in (growing out of its parent) lets clicks through to what is under it,
    /// instead of an invisible page taking them.
    override func hitTest(_ point: NSPoint) -> NSView? {
        alphaValue < 0.05 ? nil : super.hitTest(point)
    }

    func applyConfig(_ config: AppConfig) {
        layer?.cornerRadius = isFocusModeView ? 0 : config.tabs.cornerRadius
        webView.allowsBackForwardNavigationGestures = config.browser.allowsBackForwardSwipe
        if header.height != config.tabs.headerHeight {
            header.height = config.tabs.headerHeight
            contentSize = .zero
        }
    }

    private var identity: (label: String?, color: String?, title: String)?

    /// The tab's label and color: a colored strip on the header, and both in its VoiceOver name.
    func updateIdentity(label: String?, color: String?, title: String) {
        if let identity, identity == (label, color, title) { return }
        identity = (label, color, title)
        header.tint = color.flatMap(NSColor.init(hex:))
        refreshPlaceholder()
        var name = title
        if let label, !label.isEmpty { name = "\(label): \(title)" }
        if let color { name += ", \(Theme.colorName(color))" }
        setAccessibilityLabel(name)
    }

    func applyPageZoom(_ zoom: CGFloat) {
        webView.pageZoom = zoom
    }

    /// Places the tab: `screenFrame` on screen, `worldSize` as its internal coordinate space.
    func place(screenFrame: CGRect, worldSize: CGSize) {
        if frame != screenFrame { frame = screenFrame }
        // Below ~16 pt on screen the header's buttons can't be hit anyway; hiding them also
        // spares re-rendering them on every zoom step.
        header.isCompact = header.height * screenFrame.width / max(worldSize.width, 1) < 16
        if bounds.size != worldSize || bounds.origin != .zero {
            setBoundsOrigin(.zero)
            setBoundsSize(worldSize)
        }
        if contentSize != worldSize {
            contentSize = worldSize
            let h = header.height
            header.frame = CGRect(x: 0, y: 0, width: worldSize.width, height: h)
            header.layoutContent()
            webView.frame = CGRect(x: 0, y: h, width: worldSize.width, height: max(0, worldSize.height - h))
            snapshotView?.frame = webView.frame
            placeholderView?.frame = webView.frame
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.borderColor = NSColor.separatorColor.cgColor
        guard placeholderView != nil else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            placeholderView?.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        }
        refreshPlaceholder()
    }

    // MARK: Placeholder

    /// Shows the tab's site and title until its page has drawn something, and nothing once it
    /// has or while a snapshot stands in for it. Drawn the first time the tab is on screen.
    func refreshPlaceholder() {
        guard !hasDrawnPage, !isShowingSnapshot, let store = canvas?.store, let node = store.node(nodeID) else {
            placeholderView?.removeFromSuperview()
            placeholderView = nil
            placeholderContent = nil
            placeholderPending = false
            return
        }
        let content = TabPlaceholder.Content(title: node.title, url: node.url, tint: node.color ?? store.structure.colors[node.id],
                                             isDark: effectiveAppearance.isDark)
        let view = placeholderView ?? {
            let view = NSImageView()
            view.imageScaling = .scaleProportionallyUpOrDown
            view.imageAlignment = .alignTopLeft
            view.wantsLayer = true
            effectiveAppearance.performAsCurrentDrawingAppearance {
                view.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
            }
            view.setAccessibilityElement(false)
            addSubview(view, positioned: .below, relativeTo: header)
            placeholderView = view
            return view
        }()
        view.frame = webView.frame
        guard content != placeholderContent else { placeholderPending = false; return }
        // Drawing one takes about half a millisecond, so a first overview of many tabs spreads them
        // over a few frames; until then the card is blank, as it was before.
        guard canvas?.mayDrawPlaceholder() ?? true else { placeholderPending = true; return }
        placeholderPending = false
        placeholderContent = content
        view.image = TabPlaceholder.image(content)
    }

    /// The page has started drawing: the placeholder goes.
    private func pageDidDraw() {
        guard !hasDrawnPage else { return }
        hasDrawnPage = true
        refreshPlaceholder()
    }

    // MARK: Snapshots

    /// Shows a still image of the page instead of the live view (or goes back to live).
    func setSnapshotMode(_ on: Bool) {
        guard on != wantsSnapshot else { return }
        wantsSnapshot = on
        snapshotRequest += 1
        if on {
            takeSnapshot(afterScreenUpdates: false)
        } else {
            // A hibernating tab has nothing live to show; its snapshot stays until it wakes.
            guard !isHibernating else { return }
            snapshotView?.removeFromSuperview()
            snapshotView = nil
            webView.isHidden = false
            isShowingSnapshot = false
            refreshPlaceholder()
        }
    }

    /// Replaces the live page with a still image while zoomed out. A page that first loads while
    /// zoomed out has never been drawn on screen, so it is snapshotted once it has loaded.
    private func takeSnapshot(afterScreenUpdates: Bool) {
        guard wantsSnapshot, hasStartedLoading, webView.url != nil else { return }
        snapshotRequest += 1
        let request = snapshotRequest
        let configuration = WKSnapshotConfiguration()
        // Shown at under `snapshotBelowZoom` of full size, so a small image is plenty.
        configuration.snapshotWidth = NSNumber(value: Double(max(160, min(480, webView.bounds.width * max(config.tabs.snapshotBelowZoom, 0.1) * 1.2))))
        configuration.afterScreenUpdates = afterScreenUpdates
        webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            MainActor.assumeIsolated {
                guard let self, self.wantsSnapshot, request == self.snapshotRequest, let image else { return }
                self.showSnapshot(image)
            }
        }
    }

    private func showSnapshot(_ image: NSImage) {
        let view = snapshotView ?? {
            let view = NSImageView()
            view.imageScaling = .scaleAxesIndependently
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
            view.setAccessibilityElement(false)
            addSubview(view, positioned: .below, relativeTo: header)
            snapshotView = view
            return view
        }()
        view.image = image
        view.frame = webView.frame
        webView.isHidden = true
        isShowingSnapshot = true
        refreshPlaceholder()
    }

    // MARK: Loading

    /// Loads the tab the first time it comes into view (lazy restore), with its back/forward
    /// history if it was saved.
    func loadIfNeeded(url: String) {
        guard !hasStartedLoading else { return }
        hasStartedLoading = true
        if isHibernating {
            isHibernating = false
            if let state = hibernatedState ?? canvas?.store.tabState(for: nodeID) {
                hibernatedState = nil
                webView.interactionState = state
                if webView.url != nil || webView.isLoading { return }
            }
        } else if config.persistence.restoreTabHistory, let store = canvas?.store, let state = store.tabState(for: nodeID) {
            webView.interactionState = state
            if webView.url != nil || webView.isLoading { return }
        }
        if let target = URL(string: url), !url.isEmpty {
            webView.load(URLRequest(url: target))
        } else {
            showStartPage()
        }
    }

    func load(input: String) {
        hasStartedLoading = true
        guard let url = URLInput.url(from: input, searchTemplate: config.browser.searchEngine) else { return }
        webView.load(URLRequest(url: url))
    }

    func showStartPage() {
        webView.loadHTMLString(StartPage.html, baseURL: nil)
    }

    /// WebKit's back/forward list and scroll position, for restoring after a relaunch.
    func interactionStateData() -> Data? {
        guard hasStartedLoading, webView.url != nil else { return nil }
        return webView.interactionState as? Data
    }

    func teardown() {
        observations.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    func requestClose() { canvas?.store.closeNodes([nodeID]) }
    func requestToggleCollapse() { canvas?.store.toggleCollapsed(nodeID) }

    // MARK: Observation

    private func observeWebView() {
        observations = [
            webView.observe(\.title) { [weak self] _, _ in self?.webViewStateChanged() },
            webView.observe(\.url) { [weak self] _, _ in self?.webViewStateChanged() },
            webView.observe(\.canGoBack) { [weak self] _, _ in self?.webViewStateChanged() },
            webView.observe(\.canGoForward) { [weak self] _, _ in self?.webViewStateChanged() },
            webView.observe(\.isLoading) { [weak self] _, _ in self?.webViewStateChanged() },
            webView.observe(\.estimatedProgress) { [weak self] _, _ in self?.webViewStateChanged() },
        ]
    }

    nonisolated private func webViewStateChanged() {
        MainActor.assumeIsolated { self.refreshFromWebView() }
    }

    func refreshFromWebView() {
        let url = webView.url.map { $0.absoluteString == "about:blank" ? "" : $0.absoluteString } ?? ""
        header.update(url: url, canGoBack: webView.canGoBack, canGoForward: webView.canGoForward,
                      isLoading: webView.isLoading, progress: webView.estimatedProgress)
        refreshBackForward()
        let title = webView.title ?? ""
        canvas?.store.updateNodeMetadata(nodeID, url: webView.url == nil ? nil : url,
                                         title: url.isEmpty && title.isEmpty ? "New Tab" : title)
    }

    /// ‹ and ›: at the page's first page, ‹ goes back to the tab you came from (and says which); at
    /// its last, › to the tab you went back from.
    func refreshBackForward() {
        let store = canvas?.store
        let backTab = webView.canGoBack ? nil : store?.tabBefore(nodeID)
        let forwardTab = webView.canGoForward ? nil : store?.tabAfter(nodeID)
        header.backButton.isEnabled = webView.canGoBack || backTab != nil
        header.forwardButton.isEnabled = webView.canGoForward || forwardTab != nil
        header.backButton.toolTip = backTab.flatMap { store?.node($0)?.displayName }.map { "Back to \($0)" } ?? "Back"
        header.forwardButton.toolTip = forwardTab.flatMap { store?.node($0)?.displayName }.map { "Forward to \($0)" } ?? "Forward"
    }

    /// Hands the page's visible text to the store, for Find Tab. Runs in an isolated world, so the
    /// page's own scripts can't interfere.
    func capturePageText() {
        guard let store = canvas?.store, store.config.browser.indexPageText,
              let url = webView.url, ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { return }
        let id = nodeID
        let address = url.absoluteString
        webView.callAsyncJavaScript("const b = document.body; return b ? b.innerText.slice(0, limit) : '';",
                                    arguments: ["limit": store.config.browser.pageTextLimit * 2], in: nil, in: .defaultClient) { [weak store] result in
            MainActor.assumeIsolated {
                guard case let .success(value) = result, let text = value as? String else { return }
                store?.recordPageText(id, url: address, text: text)
            }
        }
    }

    private func fetchFavicon() {
        let script = """
        (() => {
          const links = [...document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"]')];
          const size = l => parseInt(((l.sizes && l.sizes.value) || '0').split('x')[0]) || 16;
          links.sort((a, b) => Math.abs(size(a) - 64) - Math.abs(size(b) - 64));
          return links.length ? links[0].href : (location.protocol.startsWith('http') ? location.origin + '/favicon.ico' : '');
        })()
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            MainActor.assumeIsolated {
                guard let self, let href = result as? String, let url = URL(string: href) else { return }
                FaviconCache.shared.image(for: url) { [weak self] image in
                    self?.favicon = image
                    self?.canvas?.overlay.needsDisplay = true
                }
            }
        }
    }
}

// MARK: - Navigation

extension NodeView: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.allowsContentJavaScript = config.browser.javaScriptEnabled
        if navigationAction.shouldPerformDownload { return (.download, preferences) }
        let flags = navigationAction.modifierFlags
        let fromThisPage = (navigationAction.sourceFrame as WKFrameInfo?)?.webView === webView
        if Self.opensChildTab(type: navigationAction.navigationType, flags: flags, buttons: navigationAction.buttonNumber,
                              fromThisPage: fromThisPage),
           let url = navigationAction.request.url {
            // Shift flips between opening in the background and going to the new tab.
            var focus = config.spawn.commandClick
            if flags.contains(.shift) { focus = focus == .background ? .reveal : .background }
            canvas?.store.openLink(from: nodeID, url: url.absoluteString, focus: focus)
            return (.cancel, preferences)
        }
        return (.allow, preferences)
    }

    /// ⌘-click or middle-click on a link in this page opens it as a child tab.
    ///
    /// WebKit gives the buttons as bits: 1 left, 2 right, 4 middle. A link chosen from the
    /// right-click menu arrives with the right button, and a tab WebKit opened for a link (target
    /// "_blank", Open Link in New Tab) loads it with the click that made it, from the opener: those
    /// stay where they are, or every such link would make a second tab.
    nonisolated static func opensChildTab(type: WKNavigationType, flags: NSEvent.ModifierFlags, buttons: Int, fromThisPage: Bool) -> Bool {
        guard type == .linkActivated, fromThisPage else { return false }
        return flags.contains(.command) || buttons & 4 != 0
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = DownloadManager.shared
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = DownloadManager.shared
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // The new page is replacing the old one on screen from here on.
        if webView === self.webView { pageDidDraw() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        fetchFavicon()
        capturePageText()
        if let url = webView.url?.absoluteString, canvas?.store.isPrivate(nodeID) == false { canvas?.store.recordVisit(url: url, title: webView.title ?? "") }
        // Many pages fill in their content (and title) after load; look again a little later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak webView] in
            guard let self, let webView, self.webView === webView, !webView.isLoading else { return }
            self.capturePageText()
            self.takeSnapshot(afterScreenUpdates: true)
            if let url = webView.url?.absoluteString, self.canvas?.store.isPrivate(self.nodeID) == false {
                self.canvas?.store.recordVisit(url: url, title: webView.title ?? "", countVisit: false)
            }
        }
        canvas?.store.pageDidFinishLoading(nodeID)
        takeSnapshot(afterScreenUpdates: true)
        // A woken tab keeps showing its old snapshot until the page is back.
        if !wantsSnapshot, snapshotView != nil {
            snapshotView?.removeFromSuperview()
            snapshotView = nil
            webView.isHidden = false
            isShowingSnapshot = false
            refreshPlaceholder()
        }
        if config.persistence.restoreTabHistory, let data = interactionStateData() {
            canvas?.store.writeTabState(data, for: nodeID)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled, nsError.domain != "WebKitErrorDomain" || nsError.code != 102 else { return }
        webView.loadHTMLString(StartPage.error(nsError.localizedDescription, url: (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString),
                               baseURL: nil)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

// MARK: - UI (popups, dialogs, permissions)

extension NodeView: WKUIDelegate {
    /// Links with target="_blank" and window.open() become child tabs; a link chosen from the
    /// page's menu opens as a child tab, a private one or in a new canvas (`openFromMenu`).
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let page = webView as? BrowserWebView, let destination = page.nextPopup {
            page.nextPopup = nil
            if let url = navigationAction.request.url?.absoluteString { openFromMenu(url, in: destination) }
            return nil
        }
        return canvas?.spawnChildWebView(parent: nodeID, configuration: configuration, url: navigationAction.request.url)
    }

    /// A link chosen from the page's menu opens the way ⌘-click opens it: behind you unless
    /// `spawn.commandClick` says otherwise, and a link this page already opened gives that tab
    /// back. It loads the link itself (a private tab couldn't share this page's cookies anyway).
    func openFromMenu(_ url: String, in destination: BrowserWebView.PopupDestination) {
        guard let store = canvas?.store else { return }
        let focus = store.config.spawn.commandClick
        switch destination {
        case .newTab: store.openLink(from: nodeID, url: url, focus: focus)
        case .newCanvas: store.browser?.newCanvas(url: url)
        case .privateTab: store.openChild(of: nodeID, url: url, focus: focus, isPrivate: true)
        }
    }

    func webViewDidClose(_ webView: WKWebView) { requestClose() }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host() ?? "This page says"
        alert.informativeText = message
        alert.runModal()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host() ?? "This page says"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(string: defaultText ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return panel.runModal() == .OK ? panel.urls : nil
    }
}
