import AppKit
import CanvasCore
import UniformTypeIdentifiers

extension NSPasteboard.PasteboardType {
    static let canvasItems = NSPasteboard.PasteboardType("io.github.thomascamminady.infinitybrowser.items")
}

/// What gets copied: a slice of the document.
private struct ClipboardPayload: Codable {
    var nodes: [BrowserNode]
    var annotations: [Annotation]
}

extension CanvasView {
    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if event.keyCode == 49 { // space: temporary hand tool
            if !event.isARepeat { isSpaceHeld = true; window?.invalidateCursorRects(for: self); NSCursor.openHand.set() }
            return
        }

        switch event.keyCode {
        case 51, 117: // delete, forward delete
            store.deleteSelection(); return
        case 53: // escape
            if store.showingHelp { store.showingHelp = false; return }
            if !store.selection.isEmpty { store.selection = [] } else { store.tool = .select }
            return
        case 36, 76: // return
            if let id = store.selectedNodeIDs.first {
                if flags.contains(.command) { store.focusNode(id) } else { focusAddressField(of: id) }
            } else if let annotation = store.selectedAnnotations.first, annotation.kind.isShape || annotation.kind == .text {
                beginEditing(annotationID: annotation.id)
            }
            return
        case 123, 124, 125, 126: // arrows nudge
            let step: CGFloat = flags.contains(.shift) ? 10 * CanvasStore.gridSize / 2 : 1
            let delta: CGPoint = switch event.keyCode {
            case 123: CGPoint(x: -step, y: 0)
            case 124: CGPoint(x: step, y: 0)
            case 125: CGPoint(x: 0, y: step)
            default: CGPoint(x: 0, y: -step)
            }
            store.nudgeSelection(by: delta)
            return
        default:
            break
        }

        if flags.isEmpty || flags == .shift, let character = characters.first {
            if flags == .shift, character == "1" || event.characters == "!" { store.zoomToFitAll(); return }
            if flags == .shift, character == "2" || event.characters == "@" { store.zoomToSelection(); return }
            if event.characters == "?" { store.showingHelp.toggle(); return }
            if flags.isEmpty, character == "q" { store.toolLocked.toggle(); return }
            if flags.isEmpty, character == "g" { store.showGrid.toggle(); return }
            if flags.isEmpty, let tool = Tool.forKey(character) { store.tool = tool; return }
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            isSpaceHeld = false
            window?.invalidateCursorRects(for: self)
            return
        }
        super.keyUp(with: event)
    }

    // MARK: Standard edit actions (Edit menu → first responder)

    override func selectAll(_ sender: Any?) { store.selectAll() }
    @objc func delete(_ sender: Any?) { store.deleteSelection() }
    @objc func duplicate(_ sender: Any?) { store.duplicateSelection() }

    @objc func copy(_ sender: Any?) {
        let payload = ClipboardPayload(
            nodes: store.document.nodes.filter { store.selection.contains($0.id) },
            annotations: store.selectedAnnotations
        )
        guard !payload.nodes.isEmpty || !payload.annotations.isEmpty,
              let data = try? JSONEncoder().encode(payload) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .canvasItems)
        let text = (payload.nodes.map(\.url) + payload.annotations.map(\.text)).filter { !$0.isEmpty }.joined(separator: "\n")
        if !text.isEmpty { pasteboard.setString(text, forType: .string) }
    }

    @objc func cut(_ sender: Any?) {
        copy(sender)
        store.deleteSelection()
    }

    @objc func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let target = bounds.contains(lastMouseLocation) ? store.camera.toWorld(lastMouseLocation)
            : store.camera.worldCenter(viewSize: bounds.size)

        if let data = pasteboard.data(forType: .canvasItems),
           let payload = try? JSONDecoder().decode(ClipboardPayload.self, from: data) {
            pasteItems(payload, at: target)
        } else if let url = pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL, url.scheme?.hasPrefix("http") == true {
            openTab(url.absoluteString, at: target)
        } else if let string = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty {
            if !string.contains(" "), !string.contains("\n"), let url = URLInput.url(from: string), url.host() != "duckduckgo.com" {
                openTab(url.absoluteString, at: target)
            } else {
                var annotation = Annotation(kind: .text, rect: CGRect(origin: target, size: .zero), text: string, style: store.style,
                                            scale: store.newAnnotationScale)
                annotation.rect.size = TextMetrics.size(of: annotation)
                store.addAnnotation(annotation)
            }
        }
    }

    private func pasteItems(_ payload: ClipboardPayload, at target: CGPoint) {
        let rects = payload.nodes.map(\.frame) + payload.annotations.map(\.bounds)
        guard let bounds = rects.unionRect else { return }
        let offset = target - bounds.center
        var idMap: [UUID: UUID] = [:]
        for node in payload.nodes { idMap[node.id] = UUID() }
        var newIDs: Set<UUID> = []
        store.perform("Paste") { doc in
            for node in payload.nodes {
                var copy = node
                copy.id = idMap[node.id]!
                copy.parentID = node.parentID.flatMap { idMap[$0] }
                copy.frame = node.frame.translated(by: offset)
                doc.nodes.append(copy)
                newIDs.insert(copy.id)
            }
            for annotation in payload.annotations {
                var copy = annotation
                copy.id = UUID()
                copy.translate(by: offset)
                doc.annotations.append(copy)
                newIDs.insert(copy.id)
            }
        }
        store.selection = newIDs
    }

    func openTab(_ url: String, at world: CGPoint) {
        let size = BrowserNode.defaultSize
        let frame = CGRect(x: world.x - size.width / 2, y: world.y - 20, width: size.width, height: size.height)
        store.addNode(url: url, frame: frame)
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)), #selector(duplicate(_:)):
            return !store.selection.isEmpty
        default:
            return true
        }
    }

    // MARK: Context menus

    override func menu(for event: NSEvent) -> NSMenu? {
        let screen = convert(event.locationInWindow, from: nil)
        lastMouseLocation = screen
        if let id = nodeLabel(at: screen) { return contextMenu(forNode: id) }
        if let annotation = annotation(at: screen) {
            if !store.selection.contains(annotation.id) { store.selection = [annotation.id] }
            return annotationMenu()
        }
        let world = store.camera.toWorld(screen)
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("New Tab Here", symbol: "plus.square") { [weak self] in
            guard let self else { return }
            let size = BrowserNode.defaultSize
            let id = self.store.addNode(url: "", frame: CGRect(origin: world, size: size))
            self.focusAddressField(of: id)
        })
        menu.addItem(ClosureMenuItem("Paste", symbol: "doc.on.clipboard") { [weak self] in self?.paste(nil) })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Tidy Up Tabs", symbol: "rectangle.3.group") { [weak self] in self?.store.tidyUp() })
        menu.addItem(ClosureMenuItem("Zoom to Fit", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in self?.store.zoomToFitAll() })
        menu.addItem(ClosureMenuItem("Select All", symbol: "checkmark.rectangle.stack") { [weak self] in self?.store.selectAll() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(store.showGrid ? "Hide Grid" : "Show Grid", symbol: "circle.grid.3x3") { [weak self] in
            self?.store.showGrid.toggle()
        })
        return menu
    }

    func contextMenu(forNode id: UUID) -> NSMenu {
        if !store.selection.contains(id) { store.selection = [id] }
        let menu = NSMenu()
        let node = store.node(id)
        menu.addItem(ClosureMenuItem("Focus Tab", symbol: "scope") { [weak self] in self?.store.focusNode(id) })
        menu.addItem(ClosureMenuItem("Fill Window", symbol: "macwindow") { [weak self] in self?.store.fillWindow(with: id) })
        menu.addItem(ClosureMenuItem("Open Copy as Child", symbol: "arrow.turn.down.right") { [weak self] in
            guard let self, let url = node?.url else { return }
            self.store.openChild(of: id, url: url, reveal: true)
        })
        menu.addItem(ClosureMenuItem("New Child Tab", symbol: "plus.square.on.square") { [weak self] in
            guard let self else { return }
            let child = self.store.openChild(of: id, url: "", reveal: true)
            self.focusAddressField(of: child)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Select Subtree", symbol: "point.3.connected.trianglepath.dotted") { [weak self] in
            self?.store.selectSubtree(of: id)
        })
        if store.document.hasChildren(id) {
            menu.addItem(ClosureMenuItem(node?.isCollapsed == true ? "Expand Children" : "Collapse Children",
                                         symbol: "chevron.down.circle") { [weak self] in self?.store.toggleCollapsed(id) })
        }
        menu.addItem(ClosureMenuItem("Detach from Parent", symbol: "scissors") { [weak self] in
            self?.store.perform("Detach Tab") { doc in
                if let i = doc.nodeIndex(id) { doc.nodes[i].parentID = nil }
            }
        })
        menu.addItem(ClosureMenuItem("Copy Address", symbol: "link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(node?.url ?? "", forType: .string)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Close Tab", symbol: "xmark") { [weak self] in self?.store.closeNodes([id]) })
        if store.document.hasChildren(id) {
            menu.addItem(ClosureMenuItem("Close Tab and Children", symbol: "xmark.square") { [weak self] in
                self?.store.closeNodes([id], includingDescendants: true)
            })
        }
        return menu
    }

    private func annotationMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Bring to Front", symbol: "square.3.layers.3d.top.filled") { [weak self] in self?.store.setLayer(.front) })
        menu.addItem(ClosureMenuItem("Send Behind Tabs", symbol: "square.3.layers.3d.bottom.filled") { [weak self] in self?.store.setLayer(.back) })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Duplicate", symbol: "plus.square.on.square") { [weak self] in self?.store.duplicateSelection() })
        menu.addItem(ClosureMenuItem("Copy", symbol: "doc.on.doc") { [weak self] in self?.copy(nil) })
        menu.addItem(ClosureMenuItem("Delete", symbol: "trash") { [weak self] in self?.store.deleteSelection() })
        return menu
    }

    // MARK: Drag & drop of links

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self, NSString.self]) ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let point = store.camera.toWorld(convert(sender.draggingLocation, from: nil))
        let pasteboard = sender.draggingPasteboard
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            for (i, url) in urls.enumerated() {
                openTab(url.absoluteString, at: point + CGPoint(x: CGFloat(i) * 60, y: CGFloat(i) * 60))
            }
            return true
        }
        if let string = pasteboard.string(forType: .string), let url = URLInput.url(from: string) {
            openTab(url.absoluteString, at: point)
            return true
        }
        return false
    }
}

/// An `NSMenuItem` that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
