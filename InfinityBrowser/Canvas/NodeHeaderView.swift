import AppKit

/// The toolbar strip at the top of every tab: navigation buttons, the address field, the
/// collapse toggle and the close button. Dragging its empty area moves the tab.
@MainActor
final class NodeHeaderView: NSView, NSTextFieldDelegate {
    static let height: CGFloat = 40

    weak var nodeView: NodeView?
    let backButton = NodeHeaderView.button("chevron.left", "Back")
    let forwardButton = NodeHeaderView.button("chevron.right", "Forward")
    let reloadButton = NodeHeaderView.button("arrow.clockwise", "Reload")
    let collapseButton = NSButton(title: "", target: nil, action: nil)
    let closeButton = NodeHeaderView.button("xmark", "Close Tab")
    let addressField = NSTextField()
    let progressBar = NSView()
    private var isEditingAddress = false
    private var displayedURL = ""

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizesSubviews = false

        for button in [backButton, forwardButton, reloadButton, closeButton] {
            button.target = self
            addSubview(button)
        }
        backButton.action = #selector(goBack)
        forwardButton.action = #selector(goForward)
        reloadButton.action = #selector(reloadOrStop)
        closeButton.action = #selector(close)

        collapseButton.bezelStyle = .inline
        collapseButton.isBordered = true
        collapseButton.font = .systemFont(ofSize: 11, weight: .semibold)
        collapseButton.target = self
        collapseButton.action = #selector(toggleCollapse)
        collapseButton.toolTip = "Collapse or expand child tabs"
        collapseButton.isHidden = true
        addSubview(collapseButton)

        addressField.isBordered = false
        addressField.drawsBackground = true
        addressField.backgroundColor = .textBackgroundColor.withAlphaComponent(0.6)
        addressField.focusRingType = .none
        addressField.font = .systemFont(ofSize: 13)
        addressField.placeholderString = "Search or enter address"
        addressField.lineBreakMode = .byTruncatingTail
        addressField.usesSingleLineMode = true
        addressField.cell?.isScrollable = true
        addressField.wantsLayer = true
        addressField.layer?.cornerRadius = 7
        addressField.delegate = self
        addressField.setAccessibilityLabel("Address and search")
        addSubview(addressField)

        progressBar.wantsLayer = true
        progressBar.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        progressBar.isHidden = true
        addSubview(progressBar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func button(_ symbol: String, _ tooltip: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        let button = NSButton(image: image ?? NSImage(), target: nil, action: nil)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = tooltip
        return button
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    func layoutContent() {
        let h = Self.height
        let size: CGFloat = 28
        let y = (h - size) / 2
        backButton.frame = NSRect(x: 8, y: y, width: size, height: size)
        forwardButton.frame = NSRect(x: 36, y: y, width: size, height: size)
        reloadButton.frame = NSRect(x: 64, y: y, width: size, height: size)
        closeButton.frame = NSRect(x: bounds.width - 8 - size, y: y, width: size, height: size)
        var right = closeButton.frame.minX - 6
        if !collapseButton.isHidden {
            let width = max(44, collapseButton.intrinsicContentSize.width + 8)
            collapseButton.frame = NSRect(x: right - width, y: y + 2, width: width, height: size - 4)
            right = collapseButton.frame.minX - 6
        }
        addressField.frame = NSRect(x: 100, y: 8, width: max(40, right - 100), height: h - 16)
    }

    func update(url: String, canGoBack: Bool, canGoForward: Bool, isLoading: Bool, progress: Double) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
        reloadButton.image = NSImage(systemSymbolName: isLoading ? "xmark" : "arrow.clockwise", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        reloadButton.toolTip = isLoading ? "Stop" : "Reload"
        displayedURL = url
        if !isEditingAddress { addressField.stringValue = url }
        progressBar.isHidden = !isLoading
        progressBar.frame = NSRect(x: 0, y: Self.height - 2, width: bounds.width * max(0.05, progress), height: 2)
    }

    private var lastChildState: (Int, Bool)?

    func update(childCount: Int, collapsed: Bool) {
        if let last = lastChildState, last == (childCount, collapsed) { return }
        lastChildState = (childCount, collapsed)
        collapseButton.isHidden = childCount == 0
        collapseButton.title = collapsed ? "▸ \(childCount)" : "▾ \(childCount)"
        collapseButton.setAccessibilityLabel(collapsed ? "Expand \(childCount) child tabs" : "Collapse \(childCount) child tabs")
        layoutContent()
    }

    func focusAddress() {
        window?.makeFirstResponder(addressField)
        addressField.currentEditor()?.selectAll(nil)
    }

    // MARK: Actions

    @objc private func goBack() { nodeView?.webView.goBack() }
    @objc private func goForward() { nodeView?.webView.goForward() }
    @objc private func reloadOrStop() {
        guard let webView = nodeView?.webView else { return }
        if webView.isLoading { webView.stopLoading() } else { webView.reload() }
    }
    @objc private func close() { nodeView?.requestClose() }
    @objc private func toggleCollapse() { nodeView?.requestToggleCollapse() }

    func controlTextDidBeginEditing(_ obj: Notification) { isEditingAddress = true }

    /// Return loads what was typed; any other way of leaving the field restores the current address.
    func controlTextDidEndEditing(_ obj: Notification) {
        let movement = (obj.userInfo?["NSTextMovement"] as? Int).flatMap(NSTextMovement.init(rawValue:))
        let text = addressField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingAddress = false
        if movement == .return, !text.isEmpty {
            nodeView?.load(input: text)
            window?.makeFirstResponder(nodeView?.webView)
        } else {
            addressField.stringValue = displayedURL
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            addressField.stringValue = displayedURL
            isEditingAddress = false
            window?.makeFirstResponder(nodeView?.canvas)
            return true
        }
        return false
    }

    // MARK: Dragging the tab

    override func mouseDown(with event: NSEvent) {
        guard let nodeView, let canvas = nodeView.canvas else { return }
        if event.clickCount == 2 {
            canvas.store.focusNode(nodeView.nodeID)
            return
        }
        canvas.beginNodeDrag(nodeView.nodeID, event: event)
    }

    override func mouseDragged(with event: NSEvent) { nodeView?.canvas?.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { nodeView?.canvas?.mouseUp(with: event) }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let nodeView, let canvas = nodeView.canvas else { return nil }
        return canvas.contextMenu(forNode: nodeView.nodeID)
    }
}
