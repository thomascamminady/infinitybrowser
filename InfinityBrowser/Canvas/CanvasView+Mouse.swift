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
}

extension CanvasView {
    // MARK: Hit testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        if let editor = textEditor, editor.frame.contains(p) { return super.hitTest(point) }
        if isSpaceHeld || store.tool != .select || interaction.isActive { return self }
        if handle(at: p) != nil || annotation(at: p, layer: .front) != nil || nodeLabel(at: p) != nil { return self }
        return super.hitTest(point) ?? self
    }

    var worldTolerance: CGFloat { 6 / store.camera.zoom }

    func annotation(at screenPoint: CGPoint, layer: AnnotationLayer? = nil) -> Annotation? {
        let world = store.camera.toWorld(screenPoint)
        return store.document.annotations.reversed().first { annotation in
            (layer == nil || annotation.layer == layer) && annotation.hitTest(world, tolerance: worldTolerance)
        }
    }

    /// The tab whose floating title label is under `screenPoint`.
    func nodeLabel(at screenPoint: CGPoint) -> UUID? {
        let visible = store.document.visibleNodeIDs
        for node in store.document.nodes.reversed() where visible.contains(node.id) {
            if OverlayView.labelRect(for: store.camera.toScreen(node.frame)).contains(screenPoint) { return node.id }
        }
        return nil
    }

    /// Bounds (screen) of the current selection, if exactly one item is selected.
    var singleSelectionScreenBounds: (UUID, CGRect)? {
        guard store.selection.count == 1, let id = store.selection.first, let bounds = store.bounds(of: id) else { return nil }
        return (id, store.camera.toScreen(bounds))
    }

    func handle(at screenPoint: CGPoint) -> ResizeHandle? {
        guard let (_, rect) = singleSelectionScreenBounds, store.tool == .select else { return nil }
        for handle in ResizeHandle.allCases where OverlayView.handleRect(handle, of: rect).insetBy(dx: -4, dy: -4).contains(screenPoint) {
            return handle
        }
        return nil
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
        let world = store.camera.toWorld(screen)
        lastMouseLocation = screen
        cancelCameraAnimation()
        if textEditor != nil { endTextEditing() }
        window?.makeFirstResponder(self)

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

        if let handle = handle(at: screen), let (id, _) = singleSelectionScreenBounds, let original = store.bounds(of: id) {
            interaction = .resizing(id: id, handle: handle, start: world, original: original, before: store.document)
            return
        }

        let hitID = annotation(at: screen, layer: .front)?.id ?? nodeLabel(at: screen) ?? annotation(at: screen, layer: .back)?.id

        if event.clickCount == 2 {
            if let id = hitID, let annotation = store.annotation(id), annotation.kind.isShape || annotation.kind == .text {
                beginEditing(annotationID: id)
            } else if let id = hitID, store.node(id) != nil {
                store.focusNode(id)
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
        if store.node(id) != nil { store.activeNodeID = id }
        interaction = .moving(start: world, before: store.document, ids: store.selection)
    }

    /// Entry point for dragging a tab by its header.
    func beginNodeDrag(_ id: UUID, event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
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
        interaction = .moving(start: store.camera.toWorld(screen), before: store.document, ids: store.selection)
    }

    override func mouseDragged(with event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
        let world = store.camera.toWorld(screen)
        lastMouseLocation = screen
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
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            interaction = .idle
            guides = []
            rubberBand = nil
            overlay.needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
        switch interaction {
        case let .moving(_, before, _):
            store.commit("Move", from: before)
        case let .resizing(_, _, _, _, before):
            store.commit("Resize", from: before)
        case .drawing:
            finishDrawing()
        case .erasing:
            let ids = erasing
            erasing = []
            if !ids.isEmpty { store.perform("Erase") { $0.annotations.removeAll { ids.contains($0.id) } } }
            setNeedsRedraw()
        default:
            break
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let screen = convert(event.locationInWindow, from: nil)
        let hitID = annotation(at: screen)?.id ?? nodeLabel(at: screen)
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
        guard store.tool == .select, !isSpaceHeld, !interaction.isActive, let superview,
              hitTest(convert(screen, to: superview)) === self else { return }
        if let handle = handle(at: screen) {
            let position: NSCursor.FrameResizePosition = switch handle {
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            }
            NSCursor.frameResize(position: position, directions: .all).set()
        } else if nodeLabel(at: screen) != nil || annotation(at: screen) != nil {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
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
        let movingBounds = ids.compactMap { before.node($0)?.frame ?? before.annotation($0)?.bounds }.unionRect
        if let movingBounds, !event.modifierFlags.contains(.option) {
            let moved = movingBounds.translated(by: delta)
            if store.snapToGrid {
                delta.x += Snapping.snapToGrid(moved.minX, grid: CanvasStore.gridSize) - moved.minX
                delta.y += Snapping.snapToGrid(moved.minY, grid: CanvasStore.gridSize) - moved.minY
            } else {
                let visibleWorld = store.camera.visibleWorldRect(viewSize: bounds.size).insetBy(dx: -400, dy: -400)
                let visible = before.visibleNodeIDs
                let candidates = (before.nodes.filter { visible.contains($0.id) && !ids.contains($0.id) }.map(\.frame)
                    + before.annotations.filter { !ids.contains($0.id) }.map(\.bounds))
                    .filter { $0.intersects(visibleWorld) }
                let snap = Snapping.snap(moved, to: candidates, threshold: 7 / store.camera.zoom)
                delta = delta + snap.offset
                guides = snap.guides
            }
        }
        var doc = before
        store.translate(ids, by: delta, in: &doc)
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
        let minimum = isNode ? BrowserNode.minimumSize : CGSize(width: 4, height: 4)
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
        } else if let i = doc.annotationIndex(id) {
            doc.annotations[i].map(from: original, to: rect)
        }
        store.document = doc
        layoutNodeViews()
        setNeedsRedraw()
    }

    func items(in worldRect: CGRect) -> Set<UUID> {
        let visible = store.document.visibleNodeIDs
        let nodes = store.document.nodes.filter { visible.contains($0.id) && worldRect.intersects($0.frame) }.map(\.id)
        let annotations = store.document.annotations.filter { $0.intersects(worldRect) }.map(\.id)
        return Set(nodes + annotations)
    }

    private func autoscrollIfNeeded(_ screen: CGPoint) {
        guard case .moving = interaction else { return }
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
        overlay.needsDisplay = true
    }

    private func finishDrawing() {
        defer { draft = nil }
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
        for annotation in store.document.annotations where annotation.hitTest(world, tolerance: 10 / store.camera.zoom) {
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
