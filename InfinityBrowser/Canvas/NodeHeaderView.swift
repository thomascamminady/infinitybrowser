import AppKit
import CanvasCore

/// The toolbar strip at the top of every tab: navigation buttons, the address field, the
/// collapse toggle and the close button. Dragging its empty area moves the tab.
@MainActor
final class NodeHeaderView: NSView, NSTextFieldDelegate {
    /// Set from `tabs.headerHeight`.
    var height: CGFloat = 40

    weak var nodeView: NodeView?
    let backButton = NodeHeaderView.button("chevron.left", "Back")
    let forwardButton = NodeHeaderView.button("chevron.right", "Forward")
    let reloadButton = NodeHeaderView.button("arrow.clockwise", "Reload")
    let collapseButton = NSButton(title: "", target: nil, action: nil)
    let closeButton = NodeHeaderView.button("xmark", "Close Tab")
    let focusButton = NodeHeaderView.button("arrow.up.left.and.arrow.down.right", "Focus Mode: fill the window")
    let addressField = AddressField()
    private let privateBadge = NSImageView(image: NSImage(systemSymbolName: "eyeglasses", accessibilityDescription: "Private tab")!)

    /// A private tab: a darker header with glasses before the address.
    var isPrivate = false {
        didSet {
            guard isPrivate != oldValue else { return }
            privateBadge.isHidden = !isPrivate
            toolTip = isPrivate ? "Private tab: not saved, no history, its own cookies" : nil
            needsDisplay = true
            layoutContent()
        }
    }
    let progressBar = NSView()
    private var isEditingAddress = false
    /// Set by deleting, so the next change doesn't complete the text again.
    private var suppressCompletion = false
    var isEditing: Bool { isEditingAddress }
    private var displayedURL = ""

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizesSubviews = false

        for button in [backButton, forwardButton, reloadButton, focusButton, closeButton] {
            button.target = self
            addSubview(button)
        }
        backButton.action = #selector(goBack)
        forwardButton.action = #selector(goForward)
        reloadButton.action = #selector(reloadOrStop)
        focusButton.action = #selector(toggleFocusMode)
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
        progressBar.layer?.backgroundColor = Theme.accent.cgColor
        progressBar.isHidden = true
        addSubview(progressBar)

        privateBadge.contentTintColor = .systemIndigo
        privateBadge.isHidden = true
        addSubview(privateBadge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func button(_ symbol: String, _ tooltip: String) -> NSButton {
        let button = NSButton(image: icon(symbol), target: nil, action: nil)
        button.image?.accessibilityDescription = tooltip
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = tooltip
        return button
    }

    private static var icons: [String: NSImage] = [:]

    /// SF Symbols re-rasterize whenever their on-screen size changes, which happens to every tab
    /// on every zoom frame. Rendering each symbol once into a bitmap keeps zooming cheap.
    static func icon(_ symbol: String) -> NSImage {
        if let cached = icons[symbol] { return cached }
        guard let vector = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) else { return NSImage() }
        let size = vector.size
        let scale: CGFloat = 4 // sharp up to 200% zoom on Retina
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded(.up)),
                                         pixelsHigh: Int((size.height * scale).rounded(.up)), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)
        else { return vector }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        vector.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = true
        icons[symbol] = image
        return image
    }

    /// Hides the controls while the tab is too small on screen to use them.
    var isCompact = false {
        didSet {
            guard isCompact != oldValue else { return }
            for view in [backButton, forwardButton, reloadButton, focusButton, closeButton, addressField] as [NSView] {
                view.isHidden = isCompact
            }
            if isCompact { collapseButton.isHidden = true } else { lastChildState = nil }
        }
    }

    /// In focus mode the header is the window's toolbar: it drags the window, and its button leaves focus mode.
    var isFocusMode = false {
        didSet {
            guard isFocusMode != oldValue else { return }
            let symbol = isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            focusButton.image = Self.icon(symbol)
            focusButton.toolTip = isFocusMode ? "Show the Canvas" : "Focus Mode: fill the window"
            focusButton.setAccessibilityLabel(focusButton.toolTip)
            needsDisplay = true
        }
    }

    /// The tab's color, shown as a strip along the top edge.
    var tint: NSColor? { didSet { if tint != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        if isPrivate {
            NSColor.systemIndigo.withAlphaComponent(0.16).setFill()
            bounds.fill()
        }
        if let tint {
            tint.withAlphaComponent(0.12).setFill()
            bounds.fill()
            if !isFocusMode {
                tint.setFill()
                NSRect(x: 0, y: 0, width: bounds.width, height: 4).fill()
            }
        }
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    func layoutContent() {
        let h = height
        let size: CGFloat = min(28, h - 6)
        let y = (h - size) / 2
        backButton.frame = NSRect(x: 8, y: y, width: size, height: size)
        forwardButton.frame = NSRect(x: 36, y: y, width: size, height: size)
        reloadButton.frame = NSRect(x: 64, y: y, width: size, height: size)
        closeButton.frame = NSRect(x: bounds.width - 8 - size, y: y, width: size, height: size)
        focusButton.frame = NSRect(x: closeButton.frame.minX - 2 - size, y: y, width: size, height: size)
        var right = focusButton.frame.minX - 6
        if !collapseButton.isHidden {
            let width = max(44, collapseButton.intrinsicContentSize.width + 8)
            collapseButton.frame = NSRect(x: right - width, y: y + 2, width: width, height: size - 4)
            right = collapseButton.frame.minX - 6
        }
        let fieldHeight = min(h - 12, 26)
        var left: CGFloat = 100
        if isPrivate {
            privateBadge.frame = NSRect(x: left, y: (h - 18) / 2, width: 22, height: 18)
            left += 26
        }
        addressField.frame = NSRect(x: left, y: (h - fieldHeight) / 2, width: max(40, right - left), height: fieldHeight)
    }

    func update(url: String, canGoBack: Bool, canGoForward: Bool, isLoading: Bool, progress: Double) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
        reloadButton.image = Self.icon(isLoading ? "xmark" : "arrow.clockwise")
        reloadButton.toolTip = isLoading ? "Stop" : "Reload"
        displayedURL = url
        if !isEditingAddress { addressField.stringValue = url }
        progressBar.isHidden = !isLoading
        progressBar.frame = NSRect(x: 0, y: height - 2, width: bounds.width * max(0.05, progress), height: 2)
    }

    private var lastChildState: (Int, Bool)?

    func update(childCount: Int, collapsed: Bool) {
        if let last = lastChildState, last == (childCount, collapsed) { return }
        lastChildState = (childCount, collapsed)
        collapseButton.isHidden = childCount == 0 || isCompact
        collapseButton.title = collapsed ? "▸ \(childCount)" : "▾ \(childCount)"
        collapseButton.setAccessibilityLabel(collapsed ? "Expand \(childCount) child tabs" : "Collapse \(childCount) child tabs")
        layoutContent()
    }

    func focusAddress() {
        nodeView?.canvas?.store.prepareAddressSuggestions(editing: nodeView?.nodeID)
        window?.makeFirstResponder(addressField)
        addressField.currentEditor()?.selectAll(nil)
    }

    // MARK: Actions

    @objc private func goBack() { if let nodeView { nodeView.canvas?.store.goBack(from: nodeView.nodeID) } }
    @objc private func goForward() { if let nodeView { nodeView.canvas?.store.goForward(from: nodeView.nodeID) } }
    @objc private func reloadOrStop() {
        guard let webView = nodeView?.webView else { return }
        if webView.isLoading { webView.stopLoading() } else { webView.reload() }
    }
    @objc private func close() { nodeView?.requestClose() }
    @objc private func toggleFocusMode() {
        guard let nodeView, let store = nodeView.canvas?.store else { return }
        if isFocusMode { store.exitFocusMode() } else { store.enterFocusMode(nodeView.nodeID) }
    }
    @objc private func toggleCollapse() { nodeView?.requestToggleCollapse() }

    func controlTextDidBeginEditing(_ obj: Notification) {
        isEditingAddress = true
        nodeView?.canvas?.store.prepareAddressSuggestions(editing: nodeView?.nodeID)
    }

    /// Typing: update the suggestions and complete the text inline (the added part selected, so
    /// typing on replaces it).
    func controlTextDidChange(_ obj: Notification) {
        guard let store = nodeView?.canvas?.store, let editor = addressField.currentEditor() as? NSTextView else { return }
        let typed = addressField.stringValue
        let result = store.addressSuggestions(for: typed, editing: nodeView?.nodeID)
        AddressSuggestions.shared.show(result.suggestions, below: addressField) { [weak self] in self?.choose($0) }
        let typedLength = (typed as NSString).length
        defer { suppressCompletion = false }
        guard !suppressCompletion, let completion = result.completion,
              editor.selectedRange() == NSRange(location: typedLength, length: 0) else { return }
        let completionLength = (completion as NSString).length
        guard completionLength > typedLength else { return }
        editor.string = completion
        editor.setSelectedRange(NSRange(location: typedLength, length: completionLength - typedLength))
    }

    /// A suggestion was picked: go to the open tab, or load the page here.
    private func choose(_ suggestion: AddressSuggestion) {
        AddressSuggestions.shared.hide()
        guard let nodeView else { return }
        addressField.stringValue = displayedURL
        switch suggestion.kind {
        case let .openTab(id):
            window?.makeFirstResponder(nodeView.canvas)
            nodeView.canvas?.store.switchToTab(id, from: nodeView.nodeID)
        case .history:
            nodeView.load(input: suggestion.url)
            window?.makeFirstResponder(nodeView.webView)
        }
    }

    /// Return loads what was typed; any other way of leaving the field restores the current address.
    func controlTextDidEndEditing(_ obj: Notification) {
        AddressSuggestions.shared.hide()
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
        let suggestions = AddressSuggestions.shared
        switch selector {
        case #selector(deleteBackward(_:)), #selector(deleteForward(_:)), #selector(deleteWordBackward(_:)),
             #selector(deleteToBeginningOfLine(_:)), #selector(deleteWordForward(_:)):
            suppressCompletion = true
            return false
        case #selector(moveDown(_:)):
            return suggestions.isShowing(for: addressField) && suggestions.moveHighlight(by: 1)
        case #selector(moveUp(_:)):
            return suggestions.isShowing(for: addressField) && suggestions.moveHighlight(by: -1)
        case #selector(insertNewline(_:)):
            if suggestions.isShowing(for: addressField), let item = suggestions.highlightedItem {
                choose(item)
                return true
            }
            return false
        case #selector(cancelOperation(_:)) where suggestions.isShowing(for: addressField):
            // First Escape closes the list and drops the completion; the next one leaves the field.
            suggestions.hide()
            let range = textView.selectedRange()
            if range.length > 0, range.upperBound == (textView.string as NSString).length {
                textView.replaceCharacters(in: range, with: "")
            }
            return true
        default:
            break
        }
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
        let store = canvas.store
        if event.clickCount == 2 {
            // Like double-clicking a window's title bar: fill the window, or go back.
            store.doubleClickTab(nodeView.nodeID)
            return
        }
        if isFocusMode {
            window?.performDrag(with: event)
            return
        }
        canvas.beginNodeDrag(nodeView.nodeID, event: event)
    }

    // A drag that began on the canvas gets its end there, even if focus mode came on meanwhile;
    // otherwise the canvas would wait for it forever and keep every click.
    override func mouseDragged(with event: NSEvent) {
        if let canvas = nodeView?.canvas, !isFocusMode || canvas.interaction.isActive { canvas.mouseDragged(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        if let canvas = nodeView?.canvas, !isFocusMode || canvas.interaction.isActive { canvas.mouseUp(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let nodeView, let canvas = nodeView.canvas else { return nil }
        return canvas.contextMenu(forNode: nodeView.nodeID)
    }
}

/// The address field: its one line of text sits in the middle of the rounded field, also while
/// it is being edited. (A plain text field draws at the top of a field taller than its text.)
final class AddressField: NSTextField {
    override class var cellClass: AnyClass? {
        get { CenteredTextFieldCell.self }
        set {}
    }
}

final class CenteredTextFieldCell: NSTextFieldCell {
    /// Room before and after the text inside the rounded field.
    static let horizontalInset: CGFloat = 4
    /// Editing and selecting pass a rect that is already centered.
    private var isPlacingEditor = false

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var area = super.drawingRect(forBounds: rect)
        guard !isPlacingEditor else { return area }
        area = area.insetBy(dx: Self.horizontalInset, dy: 0)
        let height = cellSize(forBounds: rect).height
        if height < area.height {
            area.origin.y += ((area.height - height) / 2).rounded(.down)
            area.size.height = height
        }
        return area
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        let centered = drawingRect(forBounds: rect)
        isPlacingEditor = true
        defer { isPlacingEditor = false }
        super.edit(withFrame: centered, in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        let centered = drawingRect(forBounds: rect)
        isPlacingEditor = true
        defer { isPlacingEditor = false }
        super.select(withFrame: centered, in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}
