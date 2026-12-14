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
        // While Find Tab or the help sheet is up, keys meant for it can arrive here for a moment
        // before its field has focus: they must not switch tools or delete things.
        if store.showingSwitcher || store.showingHelp, event.modifierFlags.intersection([.command, .control]).isEmpty {
            if event.keyCode == 53 { // escape closes it
                store.showingSwitcher = false
                store.showingHelp = false
            } else if store.showingSwitcher, let text = event.characters, !text.isEmpty,
                      text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
                store.switcherTypeAhead += text // handed to Find Tab's field
            }
            return
        }
        if event.keyCode == 49, event.modifierFlags.intersection([.command, .option, .control]).isEmpty { // space: temporary hand tool
            if !event.isARepeat {
                isSpaceHeld = true
                hoveredNodeID = nil
                window?.invalidateCursorRects(for: self)
                NSCursor.openHand.set()
            }
            return
        }

        let key = KeyEvent(event)
        let bindings = store.keyBindings
        if let action = bindings.canvasAction(for: key), performCanvasAction(action) { return }

        // Plain arrows nudge the selection (shift: by a larger step).
        if let named = key.namedKey, ["left", "right", "up", "down"].contains(named), key.modifiers.isSubset(of: .shift),
           !store.selection.isEmpty {
            let step: CGFloat = key.modifiers.contains(.shift) ? store.gridSize * 5 : 1
            let delta: CGPoint = switch named {
            case "left": CGPoint(x: -step, y: 0)
            case "right": CGPoint(x: step, y: 0)
            case "down": CGPoint(x: 0, y: step)
            default: CGPoint(x: 0, y: -step)
            }
            store.nudgeSelection(by: delta)
            return
        }

        if let tool = bindings.tool(for: key) {
            store.tool = tool
            return
        }
        super.keyDown(with: event)
    }

    /// Runs a `keyboard.canvas` action. Returns false if it doesn't apply right now.
    func performCanvasAction(_ action: String) -> Bool {
        switch action {
        case "navigateLeft": store.navigate(.left)
        case "navigateRight": store.navigate(.right)
        case "navigateUp": store.navigate(.up)
        case "navigateDown": store.navigate(.down)
        case "toggleToolLock": store.toolLocked.toggle()
        case "toggleGrid": store.showGrid.toggle()
        case "toggleMinimap": store.setMinimapShown(!store.showMinimap)
        case "toggleFocusMode":
            guard store.focusModeTabID != nil || store.targetNodeID != nil else { return false }
            store.toggleFocusMode()
        case "showShortcuts": store.showingHelp.toggle()
        case "zoomToFit": store.zoomToFitAll()
        case "zoomToSelection": store.zoomToSelection()
        case "deleteSelection":
            guard !store.selection.isEmpty else { return false }
            store.deleteSelection()
        case "editSelection":
            if let id = store.selectedNodeIDs.first {
                focusAddressField(of: id)
            } else if let annotation = store.selectedAnnotations.first, annotation.kind.isShape || annotation.kind == .text {
                beginEditing(annotationID: annotation.id)
            } else {
                return false
            }
        case "deselect":
            if store.showingHelp { store.showingHelp = false } else if !store.selection.isEmpty { store.selection = [] } else { store.tool = .select }
        case "newChildTab":
            guard store.targetNodeID != nil else { return false }
            store.newChildTab()
        default:
            return false
        }
        return true
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            releaseSpace()
            return
        }
        super.keyUp(with: event)
    }

    /// Space no longer held: clicks reach pages and tabs again instead of panning. Also called when
    /// the canvas loses the keyboard, the window or the app, since the key-up then goes elsewhere.
    func releaseSpace() {
        guard isSpaceHeld else { return }
        isSpaceHeld = false
        window?.invalidateCursorRects(for: self)
    }

    override func resignFirstResponder() -> Bool {
        releaseSpace()
        return super.resignFirstResponder()
    }

    // MARK: Standard edit actions (Edit menu → first responder)

    override func selectAll(_ sender: Any?) { store.selectAll() }
    @objc func delete(_ sender: Any?) { store.deleteSelection() }
    @objc func duplicate(_ sender: Any?) { store.duplicateSelection() }

    @objc func copy(_ sender: Any?) {
        // Copied tabs bring their own drawings.
        let tabDrawings = store.drawingsBelonging(to: Set(store.selectedNodeIDs)).filter { !store.selection.contains($0.id) }
        let payload = ClipboardPayload(
            nodes: store.document.nodes.filter { store.selection.contains($0.id) },
            annotations: store.selectedAnnotations + tabDrawings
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
            // Shapes copied in Excalidraw arrive as its clipboard JSON.
            if Excalidraw.looksLikeScene(string), let scene = try? Excalidraw.parse(Data(string.utf8)) {
                store.insert(scene, at: target, actionName: "Paste from Excalidraw")
                return
            }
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
        let pastedTabs = Set(idMap.values)
        store.perform("Paste") { doc in
            var loose: Set<UUID> = []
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
                // With the pasted copy of its tab, or else whichever tab it lands beside.
                copy.tabID = copy.tabID.flatMap { idMap[$0] }
                copy.endTabID = copy.endTabID.flatMap { idMap[$0] }
                copy.keepAttachments(to: pastedTabs)
                if copy.tabID == nil { loose.insert(copy.id) }
                doc.annotations.append(copy)
                newIDs.insert(copy.id)
            }
            store.attachDrawings(loose, in: &doc)
        }
        store.selection = newIDs
    }

    func openTab(_ url: String, at world: CGPoint) {
        let size = config.tabs.defaultSize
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
        if let id = groupTitle(at: screen) { return groupMenu(id) }
        if let id = nodeLabel(at: screen) ?? (tabsAreObjects ? node(at: screen) : nil) { return contextMenu(forNode: id) }
        if let annotation = annotation(at: screen) {
            if !store.selection.contains(annotation.id) { store.selection = [annotation.id] }
            return annotationMenu()
        }
        if let child = edge(at: screen) { return edgeMenu(child: child) }
        let world = store.camera.toWorld(screen)
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("New Tab Here", symbol: "plus.square") { [weak self] in
            guard let self else { return }
            let size = self.config.tabs.defaultSize
            let id = self.store.addNode(url: self.config.browser.newTabURL, frame: CGRect(origin: world, size: size))
            self.focusAddressField(of: id)
        })
        menu.addItem(ClosureMenuItem("Paste", symbol: "doc.on.clipboard") { [weak self] in self?.paste(nil) })
        if let last = store.document.closedTabs.last {
            let title = last.nodes.count == 1 ? "Reopen “\(last.nodes[0].displayTitle)”" : "Reopen \(last.nodes.count) Closed Tabs"
            menu.addItem(ClosureMenuItem(title, symbol: "arrow.uturn.backward") { [weak self] in self?.store.reopenClosedTab() })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Tidy Up Tabs", symbol: "rectangle.3.group") { [weak self] in self?.store.tidyUp() })
        menu.addItem(layoutMenuItem())
        menu.addItem(ClosureMenuItem("Zoom to Fit", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in self?.store.zoomToFitAll() })
        menu.addItem(ClosureMenuItem("Select All", symbol: "checkmark.rectangle.stack") { [weak self] in self?.store.selectAll() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(store.showGrid ? "Hide Grid" : "Show Grid", symbol: "circle.grid.3x3") { [weak self] in
            self?.store.showGrid.toggle()
        })
        return menu
    }

    /// "Arrange As…": a one-off Tidy Up in another layout.
    func layoutMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Arrange As", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "point.3.filled.connected.trianglepath.dotted", accessibilityDescription: nil)
        let submenu = NSMenu()
        let options: [(String, LayoutMode, LayoutDirection?)] = [
            ("Tree, Left to Right", .tree, .right), ("Tree, Top to Bottom", .tree, .down),
            ("Tree, Right to Left", .tree, .left), ("Tree, Bottom to Top", .tree, .up),
            ("Mind Map", .mindmap, nil), ("Radial", .radial, nil),
        ]
        for (title, mode, direction) in options {
            submenu.addItem(ClosureMenuItem(title) { [weak self] in self?.store.tidyUp(mode: mode, direction: direction) })
        }
        item.submenu = submenu
        return item
    }

    func edgeMenu(child: UUID) -> NSMenu {
        let menu = NSMenu()
        let parent = store.node(child)?.parentID
        menu.addItem(ClosureMenuItem("Select Child", symbol: "arrow.down.right.circle") { [weak self] in
            self?.store.selection = [child]
            self?.store.revealNode(child)
        })
        if let parent {
            menu.addItem(ClosureMenuItem("Select Parent", symbol: "arrow.up.left.circle") { [weak self] in
                self?.store.selection = [parent]
                self?.store.revealNode(parent)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Disconnect", symbol: "scissors") { [weak self] in self?.store.connect(child, to: nil) })
        return menu
    }

    func contextMenu(forNode id: UUID) -> NSMenu {
        if !store.selection.contains(id) { store.selection = [id] }
        let menu = NSMenu()
        let node = store.node(id)
        if store.focusModeTabID == id {
            menu.addItem(ClosureMenuItem("Show Canvas", symbol: "infinity") { [weak self] in self?.store.exitFocusMode() })
        } else {
            menu.addItem(ClosureMenuItem("Focus Mode", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in
                self?.store.enterFocusMode(id)
            })
            menu.addItem(ClosureMenuItem("Zoom to Tab", symbol: "scope") { [weak self] in self?.store.focusNode(id) })
        }
        menu.addItem(ClosureMenuItem("Fill Window", symbol: "macwindow") { [weak self] in self?.store.fillWindow(with: id) })
        if let item = familyMenuItem(for: id) { menu.addItem(item) }
        menu.addItem(ClosureMenuItem("New Child Tab", symbol: "plus.square.on.square") { [weak self] in
            self?.store.newChildTab(of: id)
        })
        menu.addItem(ClosureMenuItem("Open Copy as Child", symbol: "arrow.turn.down.right") { [weak self] in
            guard let self, let url = node?.url else { return }
            self.store.openChild(of: id, url: url, focus: .reveal)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Select Subtree", symbol: "point.3.connected.trianglepath.dotted") { [weak self] in
            self?.store.selectSubtree(of: id)
        })
        menu.addItem(ClosureMenuItem("Tidy Up This Tree", symbol: "rectangle.3.group") { [weak self] in
            guard let self else { return }
            self.store.tidyUp(roots: [self.store.document.index.root(of: id)])
        })
        if store.document.hasChildren(id) {
            menu.addItem(ClosureMenuItem(node?.isCollapsed == true ? "Expand Children" : "Collapse Children",
                                         symbol: "chevron.down.circle") { [weak self] in self?.store.toggleCollapsed(id) })
        }
        if node?.parentID != nil {
            menu.addItem(ClosureMenuItem("Detach from Parent", symbol: "scissors") { [weak self] in
                self?.store.connect(id, to: nil)
            })
        }
        menu.addItem(.separator())
        let tabs = store.selectedNodeIDs.isEmpty ? [id] : store.selectedNodeIDs
        menu.addItem(ClosureMenuItem(node?.label == nil ? "Add Label…" : "Edit Label…", symbol: "tag") { [weak self] in
            self?.store.promptForLabel(tabs)
        })
        menu.addItem(colorMenuItem(current: node?.color, title: node?.parentID == nil ? "Color (Whole Tree)" : "Color") { [weak self] hex in
            self?.store.setColor(tabs, color: hex)
        })
        menu.addItem(groupingMenuItem())
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Copy Address", symbol: "link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(node?.url ?? "", forType: .string)
        })
        menu.addItem(moveToCanvasMenuItem(tabs))
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Close Tab", symbol: "xmark") { [weak self] in self?.store.closeNodes([id]) })
        if store.document.hasChildren(id) {
            menu.addItem(ClosureMenuItem("Close Tab and Children", symbol: "xmark.square") { [weak self] in
                self?.store.closeNodes([id], includingDescendants: true)
            })
        }
        return menu
    }

    /// "Go To": the tab's parent and children (and siblings), each a click away.
    func familyMenuItem(for id: UUID) -> NSMenuItem? {
        let relatives = store.relatives(of: id)
        guard !relatives.isEmpty else { return nil }
        let item = NSMenuItem(title: "Go To", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: nil)
        let submenu = NSMenu()
        var last: CanvasStore.Relation?
        for (relative, relation) in relatives {
            guard let node = store.node(relative) else { continue }
            if let last, last != relation { submenu.addItem(.separator()) }
            if last != relation {
                let heading = NSMenuItem(title: relation == .parent ? "Parent" : relation == .child ? "Children" : "Siblings", action: nil, keyEquivalent: "")
                heading.isEnabled = false
                submenu.addItem(heading)
            }
            last = relation
            let symbol = relation == .parent ? "arrow.up.left" : relation == .child ? "arrow.down.right" : "arrow.left.arrow.right"
            submenu.addItem(ClosureMenuItem(node.displayName, symbol: symbol) { [weak self] in self?.store.jumpToTab(relative) })
        }
        item.submenu = submenu
        return item
    }

    /// A palette submenu; `nil` means no color.
    func colorMenuItem(current: String?, title: String = "Color", set: @escaping (String?) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
        let submenu = NSMenu()
        let none = ClosureMenuItem("None") { set(nil) }
        none.image = Theme.swatchImage(nil)
        none.state = current == nil ? .on : .off
        submenu.addItem(none)
        submenu.addItem(.separator())
        for hex in config.edges.treePalette {
            let swatch = ClosureMenuItem(Theme.colorName(hex)) { set(hex) }
            swatch.image = Theme.swatchImage(hex)
            swatch.state = current?.uppercased() == hex.uppercased() ? .on : .off
            submenu.addItem(swatch)
        }
        item.submenu = submenu
        return item
    }

    /// "Group" submenu for the selection: new group, add to an existing one, or leave the group.
    func groupingMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Group", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "rectangle.dashed", accessibilityDescription: nil)
        let submenu = NSMenu()
        submenu.addItem(ClosureMenuItem("New Group from Selection", symbol: "plus.rectangle.on.rectangle") { [weak self] in
            self?.store.groupSelection()
        })
        let groups = store.document.groups
        if !groups.isEmpty {
            submenu.addItem(.separator())
            for group in groups.prefix(20) {
                let add = ClosureMenuItem("Add to “\(group.title.isEmpty ? "Untitled" : group.title)”") { [weak self] in
                    self?.store.addSelection(toGroup: group.id)
                }
                add.image = Theme.swatchImage(group.color)
                submenu.addItem(add)
            }
        }
        if store.selection.contains(where: { store.groupIndex.parent[$0] != nil }) {
            submenu.addItem(.separator())
            submenu.addItem(ClosureMenuItem("Remove from Group", symbol: "rectangle.badge.minus") { [weak self] in
                self?.store.ungroupSelection()
            })
        }
        item.submenu = submenu
        return item
    }

    func groupMenu(_ id: UUID) -> NSMenu {
        if !store.selection.contains(id) { store.selection = [id] }
        let menu = NSMenu()
        let group = store.groupIndex.byID[id]
        menu.addItem(ClosureMenuItem("Rename…", symbol: "pencil") { [weak self] in self?.store.promptForGroupTitle(id) })
        menu.addItem(colorMenuItem(current: group?.color) { [weak self] hex in self?.store.setGroupColor(id, color: hex) })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Select Contents", symbol: "checkmark.rectangle.stack") { [weak self] in
            self?.store.selectGroupContents(id)
        })
        menu.addItem(ClosureMenuItem("Zoom to Group", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in
            guard let self, let rect = self.store.groupLayout.rects[id] else { return }
            self.store.setCamera(self.store.fittingCamera(rect, padding: 60, maxZoom: 1), animated: true)
        })
        menu.addItem(ClosureMenuItem("Group Into New Group", symbol: "rectangle.on.rectangle") { [weak self] in
            self?.store.groupSelection()
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Ungroup", symbol: "rectangle.dashed") { [weak self] in self?.store.ungroupSelection() })
        menu.addItem(ClosureMenuItem("Close Tabs in Group", symbol: "xmark.square") { [weak self] in self?.store.closeTabs(inGroup: id) })
        return menu
    }

    /// Detach from “Tab” for drawings that belong to a tab; Attach to Nearby Tab for ones that were detached.
    private func attachmentMenuItem() -> NSMenuItem? {
        guard store.attachesDrawings else { return nil }
        let drawings = store.selectedAnnotations
        let tabs = Set(drawings.flatMap(\.tabIDs))
        if !tabs.isEmpty {
            let name = tabs.count == 1 ? tabs.first.flatMap { store.node($0)?.displayName } : nil
            let title = name.map { "Detach from “\($0)”" } ?? "Detach from Tabs"
            let item = ClosureMenuItem(title, symbol: "pin") { [weak self] in self?.store.setSelectedDrawingsStayOnCanvas(true) }
            item.toolTip = "Keep it where it is when the tab moves or closes"
            return item
        }
        guard drawings.contains(where: \.staysOnCanvas) else { return nil }
        let nearby = store.tabsForDrawings(drawings.map { var d = $0; d.staysOnCanvas = false; return d })
        let item = ClosureMenuItem("Attach to Nearby Tab", symbol: "link") { [weak self] in self?.store.setSelectedDrawingsStayOnCanvas(false) }
        item.isAvailable = !nearby.isEmpty
        return item
    }

    private func annotationMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Bring to Front", symbol: "square.3.layers.3d.top.filled") { [weak self] in self?.store.setLayer(.front) })
        menu.addItem(ClosureMenuItem("Send Behind Tabs", symbol: "square.3.layers.3d.bottom.filled") { [weak self] in self?.store.setLayer(.back) })
        if let item = attachmentMenuItem() {
            menu.addItem(.separator())
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(groupingMenuItem())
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
            // Excalidraw drawings dropped from Finder are added to the canvas.
            let drawings = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "excalidraw" }
            for url in drawings { store.importFile(url, at: point) }
            for (i, url) in urls.filter({ !drawings.contains($0) }).enumerated() {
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
final class ClosureMenuItem: NSMenuItem, NSMenuItemValidation {
    private let handler: () -> Void
    /// False shows the item greyed out (a menu otherwise enables every item with a target).
    var isAvailable = true

    init(_ title: String, symbol: String? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { isAvailable }
}

extension CanvasView {
    /// Move to Canvas ▸ New Canvas, New Private Canvas, and every other open canvas.
    func moveToCanvasMenuItem(_ tabs: [UUID]) -> NSMenuItem {
        let item = NSMenuItem(title: tabs.count > 1 ? "Move Tabs to Canvas" : "Move to Canvas", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "rectangle.portrait.and.arrow.right", accessibilityDescription: nil)
        let submenu = NSMenu()
        submenu.addItem(ClosureMenuItem("New Canvas", symbol: "plus.rectangle.on.rectangle") { [weak self] in
            self?.store.moveTabs(tabs, to: .newCanvas)
        })
        submenu.addItem(ClosureMenuItem("New Private Canvas", symbol: "eyeglasses") { [weak self] in
            self?.store.moveTabs(tabs, to: .newPrivateCanvas)
        })
        let others = (store.browser?.openCanvases ?? []).filter { $0.id != store.canvasID }
        if !others.isEmpty { submenu.addItem(.separator()) }
        for canvas in others {
            submenu.addItem(ClosureMenuItem(canvas.name, symbol: canvas.isPrivate ? "eyeglasses" : "rectangle.on.rectangle") { [weak self] in
                self?.store.moveTabs(tabs, to: .canvas(canvas.id))
            })
        }
        item.submenu = submenu
        return item
    }
}
