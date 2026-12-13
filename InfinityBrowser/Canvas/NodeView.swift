import AppKit
import CanvasCore
import WebKit

/// A browser tab on the canvas: a header plus a live `WKWebView`.
///
/// The view's bounds are always the tab's size in world units; its frame is the on-screen rect.
/// AppKit scales the content between the two, so the page lays out identically at every zoom level.
@MainActor
final class NodeView: NSView {
    let nodeID: UUID
    weak var canvas: CanvasView?
    let header = NodeHeaderView()
    let webView: WKWebView
    private(set) var hasStartedLoading = false
    private(set) var favicon: NSImage?
    var zIndex = 0
    private var observations: [NSKeyValueObservation] = []
    private var contentSize: CGSize = .zero

    static let sharedConfiguration: WKWebViewConfiguration = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        configuration.allowsAirPlayForMediaPlayback = true
        return configuration
    }()

    override var isFlipped: Bool { true }

    init(node: BrowserNode, canvas: CanvasView, configuration: WKWebViewConfiguration? = nil) {
        nodeID = node.id
        self.canvas = canvas
        webView = WKWebView(frame: .zero, configuration: configuration ?? Self.sharedConfiguration)
        super.init(frame: .zero)
        wantsLayer = true
        autoresizesSubviews = false
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor

        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isInspectable = true
        header.nodeView = self
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(node.displayTitle)
        setAccessibilityRoleDescription("tab")
        addSubview(webView)
        addSubview(header)
        observeWebView()
        // A web view created for a popup is loaded by WebKit itself.
        if configuration != nil { hasStartedLoading = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Places the tab: `screenFrame` on screen, `worldSize` as its internal coordinate space.
    func place(screenFrame: CGRect, worldSize: CGSize) {
        if frame != screenFrame { frame = screenFrame }
        if bounds.size != worldSize || bounds.origin != .zero {
            setBoundsOrigin(.zero)
            setBoundsSize(worldSize)
        }
        if contentSize != worldSize {
            contentSize = worldSize
            header.frame = CGRect(x: 0, y: 0, width: worldSize.width, height: NodeHeaderView.height)
            header.layoutContent()
            webView.frame = CGRect(x: 0, y: NodeHeaderView.height, width: worldSize.width,
                                   height: max(0, worldSize.height - NodeHeaderView.height))
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.borderColor = NSColor.separatorColor.cgColor
    }

    // MARK: Loading

    /// Loads the stored URL the first time the tab scrolls into view (lazy restore).
    func loadIfNeeded(url: String) {
        guard !hasStartedLoading else { return }
        hasStartedLoading = true
        if let target = URL(string: url), !url.isEmpty {
            webView.load(URLRequest(url: target))
        } else {
            showStartPage()
        }
    }

    func load(input: String) {
        hasStartedLoading = true
        guard let url = URLInput.url(from: input) else { return }
        webView.load(URLRequest(url: url))
    }

    func showStartPage() {
        webView.loadHTMLString(StartPage.html, baseURL: nil)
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

    private func refreshFromWebView() {
        let url = webView.url.map { $0.absoluteString == "about:blank" ? "" : $0.absoluteString } ?? ""
        header.update(url: url, canGoBack: webView.canGoBack, canGoForward: webView.canGoForward,
                      isLoading: webView.isLoading, progress: webView.estimatedProgress)
        let title = webView.title ?? ""
        setAccessibilityLabel(title.isEmpty ? (url.isEmpty ? "New Tab" : url) : title)
        canvas?.store.updateNodeMetadata(nodeID, url: webView.url == nil ? nil : url,
                                         title: url.isEmpty && title.isEmpty ? "New Tab" : title)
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
                    self?.canvas?.setNeedsRedraw()
                }
            }
        }
    }
}

// MARK: - Navigation

extension NodeView: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }
        let flags = navigationAction.modifierFlags
        let wantsNewTab = flags.contains(.command) || navigationAction.buttonNumber == 2
        if navigationAction.navigationType == .linkActivated, wantsNewTab, let url = navigationAction.request.url {
            canvas?.store.openChild(of: nodeID, url: url.absoluteString, reveal: flags.contains(.shift))
            return .cancel
        }
        return .allow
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        fetchFavicon()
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
    /// Links with target="_blank", window.open() and "Open Link in New Window" become child tabs.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        canvas?.spawnChildWebView(parent: nodeID, configuration: configuration, url: navigationAction.request.url)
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
