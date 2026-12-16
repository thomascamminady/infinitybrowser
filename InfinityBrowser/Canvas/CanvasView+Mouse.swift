import AppKit
import CanvasCore

enum ResizeHandle: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

enum Interaction {
    case idle
    case panning(last: CGPoint)
    case moving(start: CGPoint, before: CanvasDocument, ids: Set<UUID>)
    case resizing(id: UUID, handle: ResizeHandle, start: CGPoint, original: CGRect, before: CanvasDocument)
    case rubberBand(start: CGPoint, base: Set<UUID>)
    case drawing(start: CGPoint)
    case erasing
    /// Dragging out of a tab's ⊕ handle: onto a tab connects it as a child, onto empty canvas opens a new child there.
    case connecting(source: UUID, start: CGPoint, moved: Bool)
}

/// Where a connection drag would land.
enum ConnectionTarget: Equatable {
    case tab(UUID, valid: Bool)
    case canvas(CGPoint)
}

extension CanvasView {
    // MARK: Hit testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        // Maximized, the page is all there is: nothing of the canvas behind it (titles, drawings,
        // handles, tabs as objects when it was zoomed out, the tool picked there) may take its clicks.
        if store.isInFocusMode { return super.hitTest(point) ?? self }
        if let editor = textEditor, editor.frame.contains(p) { return super.hitTest(point) }
        if isSpaceHeld || store.tool != .select || interaction.isActive { return self }
        if connectionHandle(at: p) != nil || handle(at: p) != nil || annotation(at: p, layer: .front) != nil || nodeLabel(at: p) != nil {
            return self
        }
        // Zoomed far out, tabs are objects: clicks select and drag them instead of reaching the page.
        if tabsAreObjects, node(at: p) != nil { return self }
        return super.hitTest(point) ?? self
    }

    var worldTolerance: CGFloat { 6 / store.camera.zoom }

    func annotation(at screenPoint: CGPoint, layer: AnnotationLayer? = nil) -> Annotation? {
        let world = store.camera.toWorld(screenPoint)
        return store.document.annotations.reversed().first { annotation in
            (layer == nil || annotation.layer == layer) && annotation.hitTest(world, tolerance: worldTolerance) && store.isShown(annotation)
        }
    }

    /// Visible tabs, front-most first. A tab still fading in doesn't count yet.
    var nodeViewsFrontToBack: [NodeView] {
        nodeLayer.subviews.reversed().compactMap { $0 as? NodeView }.filter { !$0.isHidden && $0.alphaValue >= 0.05 }
    }

    /// The front-most tab whose on-screen frame contains `screenPoint`.
    func node(at screenPoint: CGPoint) -> UUID? {
        nodeViewsFrontToBack.first { $0.frame.contains(screenPoint) }?.nodeID
    }

    /// The tab whose floating title label is under `screenPoint`.
    func nodeLabel(at screenPoint: CGPoint) -> UUID? {
        guard config.tabs.showTitles else { return nil }
        let structure = store.structure
        for node in store.document.nodes.reversed() where structure.visibleIDs.contains(node.id) {
            let screen = store.camera.toScreen(displayFrame(node))
            guard screen.width > 24 else { continue }
            if overlay.labelRect(for: screen).contains(screenPoint) { return node.id }
        }
        return nil
    }

    /// The group whose title pill is under `screenPoint` (innermost wins).
    func groupTitle(at screenPoint: CGPoint) -> UUID? {
        let layout = store.groupLayout
        for id in layout.ordered.reversed() {
            guard let world = layout.rects[id], let group = layout.groups[id] else { continue }
            let screen = groupScreenRect(world)
            guard screen.width > 30 else { continue }
            if overlay.groupTitleRect(for: screen, title: group.title).insetBy(dx: -2, dy: -2).contains(screenPoint) { return id }
        }
        return nil
    }

    /// The edge (identified by its child tab) under `screenPoint`.
    func edge(at screenPoint: CGPoint) -> UUID? {
        let camera = store.camera
        let world = camera.toWorld(screenPoint)
        let tolerance = 6 / camera.zoom
        var best: (UUID, CGFloat)?
        for (child, route) in store.edgeRoutes {
            guard route.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(world) else { continue }
            let d = route.distance(to: world)
            if d <= tolerance, d < (best?.1 ?? .infinity) { best = (child, d) }
        }
        return best?.0
    }

    /// Bounds (screen) of the current selection, if exactly one item is selected.
    var singleSelectionScreenBounds: (UUID, CGRect)? {
        guard store.selection.count == 1, let id = store.selection.first else { return nil }
        if let node = store.node(id) { return (id, store.camera.toScreen(displayFrame(node))) }
        guard let bounds = store.annotation(id)?.bounds else { return nil }
        return (id, store.camera.toScreen(bounds))
    }

    func handle(at screenPoint: CGPoint) -> ResizeHandle? {
        guard let (_, rect) = singleSelectionScreenBounds, store.tool == .select else { return nil }
        for handle in ResizeHandle.allCases where OverlayView.handleRect(handle, of: rect).insetBy(dx: -4, dy: -4).contains(screenPoint) {
            return handle
        }
        return nil
    }

    // MARK: Connection handle

    /// The tab showing a ⊕ handle: the hovered one, else the single selected one.
    var connectionHandleNodeID: UUID? {
        guard store.tool == .select, !isSpaceHeld else { return nil }
        if case let .connecting(source, _, _) = interaction { return source }
        if interaction.isActive { return nil }
        if let hovered = hoveredNodeID, store.node(hovered) != nil { return hovered }
        let selected = store.selectedNodeIDs
        return selected.count == 1 && store.selection.count == 1 ? selected[0] : nil
    }

    func connectionHandleRect(for id: UUID) -> CGRect? {
        guard let node = store.node(id), store.structure.visibleIDs.contains(id) else { return nil }
        let screen = store.camera.toScreen(displayFrame(node))
        guard screen.width > 40, screen.height > 30 else { return nil }
        return OverlayView.connectionHandleRect(for: screen, direction: config.layout.direction)
    }

    func connectionHandle(at screenPoint: CGPoint) -> UUID? {
        guard let id = connectionHandleNodeID, let rect = connectionHandleRect(for: id) else { return nil }
        return rect.insetBy(dx: -5, dy: -5).contains(screenPoint) ? id : nil
    }

    /// Where a connection drag from `source` would land at `screenPoint`.
    func connectionTarget(from source: UUID, at screenPoint: CGPoint) -> ConnectionTarget {
        if let target = nodeViewsFrontToBack.first(where: { $0.nodeID != source && $0.frame.contains(screenPoint) })?.nodeID {
            let valid = store.document.canReparent(target, to: source) && store.node(target)?.parentID != source
            return .tab(target, valid: valid)
        }
        return .canvas(store.camera.toWorld(screenPoint))
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
        let world = store.camera.toWorld(screen)
        lastMouseLocation = screen
        cancelCameraAnimation()
        if textEditor != nil { endTextEditing() }
        window?.makeFirstResponder(self)

        if event.clickCount == 2, store.tool == .select || store.tool == .hand, isInTopStrip(screen), item(at: screen) == nil {
            zoomWindowLikeTitleBar()
            return
        }

        if isSpaceHeld || store.tool == .hand {
            interaction = .panning(last: screen)
            NSCursor.closedHand.set()
            return
        }

        switch store.tool {
        case .select:
            selectModeMouseDown(event, screen: screen, world: world)
        case .eraser:
            interaction = .erasing
            erase(at: screen)
        case .text:
            beginTextAnnotation(at: world)
            if !store.toolLocked { store.tool = .select }
        default:
            beginDrawing(at: world)
        }
    }

    private func selectModeMouseDown(_ event: NSEvent, screen: CGPoint, world: CGPoint) {
        let shift = event.modifierFlags.contains(.shift)

        if let source = connectionHandle(at: screen) {
            interaction = .connecting(source: source, start: screen, moved: false)
            NSCursor.crosshair.set()
            overlay.needsDisplay = true
            return
        }

        if let handle = handle(at: screen), let (id, _) = singleSelectionScreenBounds, let original = store.bounds(of: id) {
            finishAnimation(of: id)
            interaction = .resizing(id: id, handle: handle, start: world, original: original, before: store.document)
            return
        }

        let hitID = item(at: screen)

        if event.clickCount == 2 {
            if let id = hitID, store.groupIndex.byID[id] != nil {
                store.promptForGroupTitle(id)
            } else if let id = hitID, let annotation = store.annotation(id), annotation.kind.isShape || annotation.kind == .text {
                beginEditing(annotationID: id)
            } else if let id = hitID, store.node(id) != nil {
                store.doubleClickTab(id)
            } else if hitID == nil {
                beginTextAnnotation(at: world)
            }
            return
        }

        guard let id = hitID else {
            interaction = .rubberBand(start: world, base: shift ? store.selection : [])
            if !shift { store.selection = [] }
            return
        }

        if shift {
            if store.selection.contains(id) { store.selection.remove(id) } else { store.selection.insert(id) }
        } else if !store.selection.contains(id) {
            store.selection = [id]
        }
        if store.node(id) != nil {
            store.activeNodeID = id
            bringToFront(id)
        }
        beginMove()
    }

    private func beginMove() {
        // A selected group moves with everything in it.
        let ids = store.expandedSelection
        for id in ids { finishAnimation(of: id) }
        interaction = .moving(start: store.camera.toWorld(lastMouseLocation), before: store.document, ids: ids)
    }

    /// Entry point for dragging a tab by its header.
    func beginNodeDrag(_ id: UUID, event: NSEvent) {
        lastMouseLocation = convert(event.locationInWindow, from: nil)
        cancelCameraAnimation()
        if textEditor != nil { endTextEditing() }
        window?.makeFirstResponder(self)
        if event.modifierFlags.contains(.shift) {
            if store.selection.contains(id) { store.selection.remove(id) } else { store.selection.insert(id) }
        } else if !store.selection.contains(id) {
            store.selection = [id]
        }
        store.activeNodeID = id
        bringToFront(id)
        beginMove()
    }

    override func mouseDragged(with event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
        let world = store.camera.toWorld(screen)
        lastMouseLocation = screen
        if case let .moving(_, _, ids) = interaction, canvasBarDropTarget(at: screen, moving: ids) != nil {
            NSCursor.dragCopy.set()
            return
        }
        autoscrollIfNeeded(screen)

        switch interaction {
        case .idle:
            break
        case let .panning(last):
            var camera = store.camera
            camera.pan(byScreenDelta: screen - last)
            store.camera = camera
            interaction = .panning(last: screen)
        case let .moving(start, before, ids):
            NSCursor.closedHand.set()
            moveSelection(ids: ids, before: before, delta: world - start, event: event)
        case let .resizing(id, handle, _, original, before):
            resize(id: id, handle: handle, original: original, before: before, to: world, keepAspect: event.modifierFlags.contains(.shift))
        case let .rubberBand(start, base):
            let rect = CGRect(corner: start, world)
            rubberBand = rect
            store.selection = base.union(items(in: rect))
            overlay.needsDisplay = true
        case let .drawing(start):
            updateDraft(start: start, current: world, event: event)
        case .erasing:
            erase(at: screen)
        case let .connecting(source, start, moved):
            if !moved, screen.distance(to: start) > 4 { interaction = .connecting(source: source, start: start, moved: true) }
            overlay.needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        finishInteraction(at: convert(event.locationInWindow, from: nil))
    }

    /// Ends a drag whose mouse-up never came (it went to another app, or the view changed under it):
    /// as if the button were let go where it is now. Called when a new click starts, so a lost
    /// mouse-up can never leave the canvas holding on to every click.
    func endStaleInteraction() {
        guard interaction.isActive else { return }
        finishInteraction(at: nil)
    }

    /// The end of a drag: `screen` is where the button was let go (nil for a drag that was lost).
    private func finishInteraction(at screen: CGPoint?) {
        let finished = interaction
        interaction = .idle
        defer {
            guides = []
            rubberBand = nil
            attachPreview = nil
            overlay.needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
        switch finished {
        case let .moving(_, before, ids):
            if let screen, let target = canvasBarDropTarget(at: screen, moving: ids) {
                dropOnCanvasBar(target, moving: ids, before: before)
            } else {
                // Moved drawings now belong to the tab they were dropped on or beside.
                if store.document != before { store.attachDrawings(ids) }
                store.commit("Move", from: before)
            }
        case let .resizing(id, _, _, _, before):
            if store.document != before { store.attachDrawings([id]) }
            store.commit("Resize", from: before)
        case .drawing:
            finishDrawing()
        case .erasing:
            let ids = erasing
            erasing = []
            if !ids.isEmpty { store.perform("Erase") { $0.annotations.removeAll { ids.contains($0.id) } } }
            setNeedsRedraw()
        case let .connecting(source, _, moved):
            // A lost connection drag opens nothing.
            if let screen { finishConnection(from: source, moved: moved, at: screen) }
        default:
            break
        }
    }

    private func finishConnection(from source: UUID, moved: Bool, at screen: CGPoint) {
        guard moved else {
            // A click on ⊕ opens an empty child tab, ready for an address.
            store.newChildTab(of: source)
            return
        }
        switch connectionTarget(from: source, at: screen) {
        case let .tab(target, valid):
            if valid, store.connect(target, to: source) {
                store.selection = [target]
                store.activeNodeID = target
            } else if !valid {
                NSSound.beep()
            }
        case let .canvas(world):
            let size = store.spawnPlanner.childSize(parent: store.node(source)?.frame ?? .zero, defaultSize: config.tabs.defaultSize)
            let frame = OverlayView.dropFrame(at: world, size: size, direction: config.layout.direction)
            if let id = store.openChild(of: source, url: config.browser.newTabURL, focus: .reveal, at: frame) {
                focusAddressField(of: id)
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
        let hitID = annotation(at: screen)?.id ?? nodeLabel(at: screen) ?? (tabsAreObjects ? node(at: screen) : nil)
        if let id = hitID, !store.selection.contains(id) { store.selection = [id] }
        lastMouseLocation = screen
        super.rightMouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        interaction = .panning(last: convert(event.locationInWindow, from: nil))
    }

    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { interaction = .idle }

    override func mouseMoved(with event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
        lastMouseLocation = screen
        guard store.tool == .select, !isSpaceHeld, !interaction.isActive else {
            hoveredNodeID = nil
            return
        }
        updateHover(at: screen)
        // Redraw while near the ⊕ so it can respond to the pointer.
        if let id = connectionHandleNodeID, let rect = connectionHandleRect(for: id), rect.insetBy(dx: -24, dy: -24).contains(screen) {
            overlay.needsDisplay = true
        }

        guard let superview, hitTest(convert(screen, to: superview)) === self else { return }
        if connectionHandle(at: screen) != nil {
            NSCursor.pointingHand.set()
        } else if let handle = handle(at: screen) {
            let position: NSCursor.FrameResizePosition = switch handle {
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            }
            NSCursor.frameResize(position: position, directions: .all).set()
        } else if nodeLabel(at: screen) != nil || annotation(at: screen) != nil || (tabsAreObjects && node(at: screen) != nil) {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    /// The ⊕ handle belongs to the tab under the pointer, and stays while the pointer travels out to it.
    private func updateHover(at screen: CGPoint) {
        if let current = hoveredNodeID, let rect = connectionHandleRect(for: current), let view = nodeViews[current] {
            let corridor = rect.union(view.frame.intersection(rect.insetBy(dx: -400, dy: -10))).insetBy(dx: -10, dy: -10)
            let under = node(at: screen)
            if corridor.contains(screen), under == nil || under == current { return }
        }
        let hovered = node(at: screen) ?? nodeLabel(at: screen)
        if hovered != hoveredNodeID { hoveredNodeID = hovered }
    }

    override func resetCursorRects() {
        let cursor: NSCursor = switch store.tool {
        case .hand: .openHand
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
        addCursorRect(bounds, cursor: isSpaceHeld ? .openHand : cursor)
    }

    // MARK: Moving & resizing

    private func moveSelection(ids: Set<UUID>, before: CanvasDocument, delta rawDelta: CGPoint, event: NSEvent) {
        var delta = rawDelta
        guides = []
        let snapping = config.snapping
        let movingBounds = ids.compactMap { before.node($0)?.frame ?? before.annotation($0)?.bounds }.unionRect
        if let movingBounds, !event.modifierFlags.contains(.option) {
            let moved = movingBounds.translated(by: delta)
            if store.snapToGrid {
                delta.x += Snapping.snapToGrid(moved.minX, grid: store.gridSize) - moved.minX
                delta.y += Snapping.snapToGrid(moved.minY, grid: store.gridSize) - moved.minY
            } else if snapping.smartGuides {
                let visibleWorld = store.camera.visibleWorldRect(viewSize: bounds.size).insetBy(dx: -400, dy: -400)
                let visible = store.structure.visibleIDs
                let candidates = (before.nodes.filter { visible.contains($0.id) && !ids.contains($0.id) }.map(\.frame)
                    + before.annotations.filter { !ids.contains($0.id) }.map(\.bounds))
                    .filter { $0.intersects(visibleWorld) }
                let snap = Snapping.snap(moved, to: candidates, threshold: snapping.threshold / store.camera.zoom)
                delta = delta + snap.offset
                guides = snap.guides
            }
        }
        var doc = before
        store.translate(ids, by: delta, in: &doc)
        if store.attachesDrawings {
            // Drawings of the tabs being dragged come along.
            doc.followTabs(from: before)
            // Dragging only drawings: outline the tab they'll belong to.
            let drawings = doc.annotations.filter { ids.contains($0.id) }
            attachPreview = !drawings.isEmpty && !ids.contains(where: { doc.node($0) != nil }) ? store.tabsForDrawings(drawings, in: doc) : nil
        }
        store.document = doc
        layoutNodeViews()
        setNeedsRedraw()
    }

    private func resize(id: UUID, handle: ResizeHandle, original: CGRect, before: CanvasDocument, to world: CGPoint, keepAspect: Bool) {
        let anchor: CGPoint = switch handle {
        case .topLeft: CGPoint(x: original.maxX, y: original.maxY)
        case .topRight: CGPoint(x: original.minX, y: original.maxY)
        case .bottomLeft: CGPoint(x: original.maxX, y: original.minY)
        case .bottomRight: CGPoint(x: original.minX, y: original.minY)
        }
        let isNode = before.node(id) != nil
        let minimum = isNode ? config.tabs.minimumSize : CGSize(width: 4, height: 4)
        var width = max(abs(world.x - anchor.x), minimum.width)
        var height = max(abs(world.y - anchor.y), minimum.height)
        if keepAspect, original.width > 0, original.height > 0 {
            let scale = max(width / original.width, height / original.height)
            width = original.width * scale
            height = original.height * scale
        }
        let left = handle == .topLeft || handle == .bottomLeft
        let top = handle == .topLeft || handle == .topRight
        let rect = CGRect(x: left ? anchor.x - width : anchor.x, y: top ? anchor.y - height : anchor.y, width: width, height: height)

        var doc = before
        if let i = doc.nodeIndex(id) {
            doc.nodes[i].frame = rect
            if store.attachesDrawings { doc.followTabs(from: before) }
        } else if let i = doc.annotationIndex(id) {
            doc.annotations[i].map(from: original, to: rect)
            attachPreview = store.attachesDrawings ? store.tabsForDrawings([doc.annotations[i]], in: doc) : nil
        }
        store.document = doc
        layoutNodeViews()
        setNeedsRedraw()
    }

    func items(in worldRect: CGRect) -> Set<UUID> {
        let visible = store.structure.visibleIDs
        let nodes = store.document.nodes.filter { visible.contains($0.id) && worldRect.intersects($0.frame) }.map(\.id)
        let annotations = store.document.annotations.filter { $0.intersects(worldRect) && store.isShown($0) }.map(\.id)
        return Set(nodes + annotations)
    }

    private func autoscrollIfNeeded(_ screen: CGPoint) {
        guard config.camera.autoscroll else { return }
        switch interaction {
        case .moving, .connecting, .resizing: break
        default: return
        }
        let margin: CGFloat = 24
        var delta = CGPoint.zero
        if screen.x < margin { delta.x = 8 } else if screen.x > bounds.width - margin { delta.x = -8 }
        if screen.y < margin { delta.y = 8 } else if screen.y > bounds.height - margin { delta.y = -8 }
        guard delta != .zero else { return }
        var camera = store.camera
        camera.pan(byScreenDelta: delta)
        store.camera = camera
    }

    // MARK: Drawing tools

    private func beginDrawing(at world: CGPoint) {
        guard let kind = store.tool.annotationKind else { return }
        var annotation = Annotation(kind: kind, style: store.style, scale: store.newAnnotationScale)
        if kind.isLinear {
            annotation.points = kind == .freehand ? [world] : [world, world]
        } else {
            annotation.rect = CGRect(origin: world, size: .zero)
        }
        draft = annotation
        interaction = .drawing(start: world)
        overlay.needsDisplay = true
    }

    private func updateDraft(start: CGPoint, current: CGPoint, event: NSEvent) {
        guard var annotation = draft else { return }
        let shift = event.modifierFlags.contains(.shift)
        let fromCenter = event.modifierFlags.contains(.option)
        switch annotation.kind {
        case .freehand:
            if let last = annotation.points.last, last.distance(to: current) * store.camera.zoom >= 1.5 {
                annotation.points.append(current)
            }
        case .line, .arrow:
            annotation.points = [start, shift ? snapAngle(current, around: start) : current]
        default:
            var corner = current
            if shift {
                let side = max(abs(current.x - start.x), abs(current.y - start.y))
                corner = CGPoint(x: start.x + (current.x >= start.x ? side : -side), y: start.y + (current.y >= start.y ? side : -side))
            }
            annotation.rect = fromCenter ? CGRect(corner: start - (corner - start), corner) : CGRect(corner: start, corner)
        }
        draft = annotation
        attachPreview = store.attachesDrawings ? store.tabsForDrawings([annotation]) : nil
        overlay.needsDisplay = true
    }

    private func finishDrawing() {
        defer {
            draft = nil
            attachPreview = nil
        }
        guard var annotation = draft else { return }
        let minimum = 3 / store.camera.zoom
        switch annotation.kind {
        case .freehand:
            annotation.points = simplify(annotation.points, epsilon: 0.6 / store.camera.zoom)
        case .line, .arrow:
            guard annotation.points[0].distance(to: annotation.points[1]) > minimum else { return }
        default:
            guard annotation.rect.width > minimum || annotation.rect.height > minimum else { return }
        }
        store.addAnnotation(annotation, select: !store.toolLocked && annotation.kind != .freehand)
        if !store.toolLocked, annotation.kind != .freehand { store.tool = .select }
    }

    private func erase(at screen: CGPoint) {
        let world = store.camera.toWorld(screen)
        for annotation in store.document.annotations where annotation.hitTest(world, tolerance: 10 / store.camera.zoom) && store.isShown(annotation) {
            erasing.insert(annotation.id)
        }
        setNeedsRedraw()
    }
}

extension Interaction {
    var isActive: Bool {
        if case .idle = self { return false }
        return true
    }
}

// MARK: - The top of the window

/// What double-clicking a title bar does, as chosen in System Settings › Desktop & Dock.
enum TitleBarDoubleClick: Equatable {
    case zoom, minimize, nothing

    /// `AppleActionOnDoubleClick`: "Fill" and "Maximize" (Zoom) both fill the screen here,
    /// "Minimize" minimizes, "None" does nothing. Unset is the system default, Fill.
    init(setting: String?) {
        switch setting {
        case "Minimize": self = .minimize
        case "None": self = .nothing
        default: self = .zoom
        }
    }

    static var current: TitleBarDoubleClick {
        TitleBarDoubleClick(setting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick"))
    }

    /// The strip that acts as a title bar: where one would be, down to the bottom of the toolbar.
    static func stripContains(_ point: CGPoint, titleBarHeight: CGFloat, toolbarBottom: CGFloat) -> Bool {
        point.y >= 0 && point.y <= max(titleBarHeight, toolbarBottom)
    }
}

extension CanvasView {
    /// The tab, drawing, label, group title or edge at a point, if any.
    func item(at screen: CGPoint) -> UUID? {
        let tabHit = tabsAreObjects ? node(at: screen) : nil
        return annotation(at: screen, layer: .front)?.id ?? groupTitle(at: screen) ?? nodeLabel(at: screen) ?? tabHit
            ?? edge(at: screen) ?? annotation(at: screen, layer: .back)?.id
    }

    /// The window has no visible title bar, so the empty canvas along the top stands in for it.
    func isInTopStrip(_ screen: CGPoint) -> Bool {
        guard let window, store.focusModeTabID == nil, !window.styleMask.contains(.fullScreen) else { return false }
        if node(at: screen) != nil { return false }
        return TitleBarDoubleClick.stripContains(screen, titleBarHeight: window.frame.height - window.contentLayoutRect.height,
                                                 toolbarBottom: store.toolbarBottom)
    }

    /// Double-clicking the top of the window does what double-clicking a title bar does.
    func zoomWindowLikeTitleBar() {
        if let window { TitleBarDoubleClick.current.perform(on: window) }
    }

    /// Tabs dragged up onto the canvas bar: the canvas tab (or + button) they would move to.
    /// Over it the tabs wait where they are instead of following the pointer.
    func canvasBarDropTarget(at screen: CGPoint, moving ids: Set<UUID>) -> CanvasDropTarget? {
        guard ids.contains(where: { store.node($0) != nil }) else { return nil }
        let target = store.browser?.canvasDropTarget(at: screen, from: store.canvasID)
        store.browser?.setDropTarget(target, from: store.canvasID)
        return target
    }

    /// Let go over the canvas bar: the tabs go back to where they were picked up (so undo in the
    /// other canvas brings them back there) and move, with the tabs below them, to that canvas.
    func dropOnCanvasBar(_ target: CanvasDropTarget, moving ids: Set<UUID>, before: CanvasDocument) {
        store.browser?.setDropTarget(nil, from: store.canvasID)
        var tabs = ids.filter { store.node($0) != nil }.sorted { $0.uuidString < $1.uuidString }
        if let active = store.activeNodeID, let i = tabs.firstIndex(of: active) { tabs.swapAt(0, i) }
        store.document = before
        store.documentDidChange()
        switch target {
        case .newCanvas: store.moveTabs(tabs, to: .newCanvas)
        case let .canvas(id): store.moveTabs(tabs, to: .canvas(id))
        }
    }
}

extension TitleBarDoubleClick {
    func perform(on window: NSWindow) {
        switch self {
        case .zoom: window.performZoom(nil)
        case .minimize: window.performMiniaturize(nil)
        case .nothing: break
        }
    }
}
