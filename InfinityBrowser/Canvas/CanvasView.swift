import AppKit
import CanvasCore
import WebKit

/// The infinite canvas. It draws the grid, tree edges and back-layer annotations itself,
/// hosts one `NodeView` per tab, and puts an `OverlayView` on top for front-layer annotations,
/// tab labels and selection chrome.
@MainActor
final class CanvasView: NSView {
    let store: CanvasStore
    let nodeLayer = PassthroughView()
    let overlay = OverlayView()
    var nodeViews: [UUID: NodeView] = [:]

    // Interaction state (see CanvasView+Mouse).
    var interaction: Interaction = .idle
    var draft: Annotation?
    var guides: [Guide] = []
    var rubberBand: CGRect?
    var erasing: Set<UUID> = []
    var isSpaceHeld = false
    var lastMouseLocation: CGPoint = .zero

    // Inline text editing (see InlineTextEditor).
    var textEditor: InlineTextEditor?
    var editingAnnotationID: UUID?
    var textEditBaseline: CanvasDocument?

    private var nextZIndex = 1
    private var monitors: [Any] = []
    private var displayLink: CADisplayLink?
    private var cameraAnimation: (from: Camera, to: Camera, start: CFTimeInterval, duration: CFTimeInterval)?
    private var frameAnimation: (from: [UUID: CGRect], to: [UUID: CGRect], start: CFTimeInterval,
                                 duration: CFTimeInterval, completion: () -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(store: CanvasStore) {
        self.store = store
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(nodeLayer)
        addSubview(overlay)
        overlay.canvas = self
        registerForDraggedTypes([.URL, .string, .fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("Canvas")
        setAccessibilityHelp("Tabs and drawings on an infinite canvas. Press question mark for keyboard shortcuts.")
        store.canvas = self
        syncNodes()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installEventMonitors()
            window?.makeFirstResponder(self)
            window?.acceptsMouseMovedEvents = true
        } else {
            monitors.forEach(NSEvent.removeMonitor)
            monitors.removeAll()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingAreas.isEmpty {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
    }

    override func layout() {
        super.layout()
        nodeLayer.frame = bounds
        overlay.frame = bounds
        if store.viewSize != bounds.size { store.viewSize = bounds.size }
        layoutNodeViews()
    }

    // MARK: Store callbacks

    func cameraDidChange() {
        layoutNodeViews()
        positionTextEditor()
        setNeedsRedraw()
    }

    func selectionDidChange() {
        for id in store.selectedNodeIDs { bringToFront(id) }
        overlay.needsDisplay = true
    }

    func toolDidChange() {
        if store.tool != .select, store.tool != .hand { store.selection = [] }
        window?.invalidateCursorRects(for: self)
        overlay.needsDisplay = true
    }

    func setNeedsRedraw() {
        needsDisplay = true
        overlay.needsDisplay = true
    }

    // MARK: Node views

    /// Creates, removes and positions node views to match the document.
    func syncNodes() {
        let ids = Set(store.document.nodes.map(\.id))
        for (id, view) in nodeViews where !ids.contains(id) {
            view.teardown()
            view.removeFromSuperview()
            nodeViews[id] = nil
        }
        for node in store.document.nodes where nodeViews[node.id] == nil {
            addNodeView(NodeView(node: node, canvas: self))
        }
        layoutNodeViews()
        setNeedsRedraw()
    }

    private func addNodeView(_ view: NodeView) {
        view.zIndex = nextZIndex
        nextZIndex += 1
        nodeViews[view.nodeID] = view
        nodeLayer.addSubview(view)
    }

    func layoutNodeViews() {
        let visible = store.document.visibleNodeIDs
        let camera = store.camera
        let viewport = bounds.insetBy(dx: -200, dy: -200)
        let childCounts = store.document.childCounts
        for node in store.document.nodes {
            guard let view = nodeViews[node.id] else { continue }
            let isVisible = visible.contains(node.id)
            if view.isHidden == isVisible { view.isHidden = !isVisible }
            guard isVisible else { continue }
            let screen = camera.toScreen(node.frame)
            view.place(screenFrame: screen, worldSize: node.frame.size)
            view.header.update(childCount: childCounts[node.id] ?? 0, collapsed: node.isCollapsed)
            if screen.intersects(viewport) { view.loadIfNeeded(url: node.url) }
        }
    }

    func bringToFront(_ id: UUID) {
        guard let view = nodeViews[id], nodeLayer.subviews.last !== view else { return }
        view.zIndex = nextZIndex
        nextZIndex += 1
        nodeLayer.sortSubviews({ a, b, _ in
            let za = (a as? NodeView)?.zIndex ?? 0
            let zb = (b as? NodeView)?.zIndex ?? 0
            return za < zb ? .orderedAscending : (za > zb ? .orderedDescending : .orderedSame)
        }, context: nil)
    }

    /// Called by WebKit for target=_blank links and window.open(): the popup becomes a child tab.
    func spawnChildWebView(parent: UUID, configuration: WKWebViewConfiguration, url: URL?) -> WKWebView? {
        guard let parentNode = store.node(parent) else { return nil }
        let frame = store.document.frameForNewChild(of: parent, size: parentNode.frame.size)
        let node = BrowserNode(parentID: parent, frame: frame, url: url?.absoluteString ?? "")
        let view = NodeView(node: node, canvas: self, configuration: configuration)
        addNodeView(view)
        store.perform("Open Link") { doc in
            if let i = doc.nodeIndex(parent) { doc.nodes[i].isCollapsed = false }
            doc.nodes.append(node)
        }
        store.selection = [node.id]
        store.activeNodeID = node.id
        store.revealNode(node.id)
        return view.webView
    }

    func focusAddressField(of id: UUID) {
        guard let view = nodeViews[id] else { return }
        view.loadIfNeeded(url: store.node(id)?.url ?? "")
        DispatchQueue.main.async { view.header.focusAddress() }
    }

    func nodeView(containing view: NSView?) -> NodeView? {
        var current = view
        while let v = current {
            if let node = v as? NodeView { return node }
            current = v.superview
        }
        return nil
    }

    // MARK: Drawing (background layer)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Theme.canvasBackground.setFill()
        dirtyRect.fill()
        let camera = store.camera
        if store.showGrid { drawGrid(ctx, camera: camera, in: dirtyRect) }

        // Back-layer annotations sit underneath the tabs.
        ctx.saveGState()
        ctx.scaleBy(x: camera.zoom, y: camera.zoom)
        ctx.translateBy(x: -camera.origin.x, y: -camera.origin.y)
        let visibleWorld = camera.toWorld(dirtyRect).insetBy(dx: -50, dy: -50)
        for annotation in store.document.annotations where annotation.layer == .back && annotation.bounds.insetBy(dx: -20, dy: -20).intersects(visibleWorld) {
            AnnotationRenderer.draw(annotation, in: ctx, hideText: annotation.id == editingAnnotationID,
                                    faded: erasing.contains(annotation.id))
        }
        ctx.restoreGState()

        drawEdges(ctx, camera: camera)
        drawShadows(ctx, camera: camera, in: dirtyRect)
    }

    private func drawGrid(_ ctx: CGContext, camera: Camera, in rect: CGRect) {
        var spacing = CanvasStore.gridSize
        while spacing * camera.zoom < 14 { spacing *= 4 }
        let screenSpacing = spacing * camera.zoom
        let world = camera.toWorld(rect)
        let startX = floor(world.minX / spacing) * spacing
        let startY = floor(world.minY / spacing) * spacing
        let dot = max(1, min(2, 1.6 * camera.zoom * 1.5))
        var dots: [CGRect] = []
        var y = startY
        while y <= world.maxY {
            var x = startX
            while x <= world.maxX {
                let p = camera.toScreen(CGPoint(x: x, y: y))
                dots.append(CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot))
                x += spacing
            }
            y += spacing
            if dots.count > 40_000 { break }
        }
        _ = screenSpacing
        ctx.setFillColor(Theme.gridDot.cgColor)
        ctx.fill(dots)
    }

    private func drawEdges(_ ctx: CGContext, camera: Camera) {
        let doc = store.document
        let visible = doc.visibleNodeIDs
        let frames = Dictionary(doc.nodes.map { ($0.id, camera.toScreen($0.frame)) }, uniquingKeysWith: { first, _ in first })
        ctx.setStrokeColor(Theme.edge.cgColor)
        ctx.setFillColor(Theme.edge.cgColor)
        ctx.setLineWidth(clamp(2.5 * camera.zoom, 1.2, 2.5))
        ctx.setLineCap(.round)
        for node in doc.nodes {
            guard let parent = node.parentID, visible.contains(node.id), visible.contains(parent),
                  let from = frames[parent], let to = frames[node.id] else { continue }
            let (start, end, c1, c2) = Self.edgeGeometry(from: from, to: to)
            let path = CGMutablePath()
            path.move(to: start)
            path.addCurve(to: end, control1: c1, control2: c2)
            ctx.addPath(path)
            ctx.strokePath()
            let r = clamp(4 * camera.zoom, 2.5, 4.5)
            ctx.fillEllipse(in: CGRect(x: start.x - r, y: start.y - r, width: 2 * r, height: 2 * r))
            ctx.fillEllipse(in: CGRect(x: end.x - r, y: end.y - r, width: 2 * r, height: 2 * r))
        }
    }

    /// A smooth connector from the side of `from` facing `to`.
    static func edgeGeometry(from: CGRect, to: CGRect) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
        let dx = to.midX - from.midX
        let dy = to.midY - from.midY
        let horizontal = abs(dx) * from.height >= abs(dy) * from.width * 0.6
        if horizontal {
            let start = CGPoint(x: dx >= 0 ? from.maxX : from.minX, y: from.midY)
            let end = CGPoint(x: dx >= 0 ? to.minX : to.maxX, y: to.midY)
            let bend = max(abs(end.x - start.x) * 0.5, 30) * (dx >= 0 ? 1 : -1)
            return (start, end, CGPoint(x: start.x + bend, y: start.y), CGPoint(x: end.x - bend, y: end.y))
        }
        let start = CGPoint(x: from.midX, y: dy >= 0 ? from.maxY : from.minY)
        let end = CGPoint(x: to.midX, y: dy >= 0 ? to.minY : to.maxY)
        let bend = max(abs(end.y - start.y) * 0.5, 30) * (dy >= 0 ? 1 : -1)
        return (start, end, CGPoint(x: start.x, y: start.y + bend), CGPoint(x: end.x, y: end.y - bend))
    }

    private func drawShadows(_ ctx: CGContext, camera: Camera, in rect: CGRect) {
        let visible = store.document.visibleNodeIDs
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6 * camera.zoom), blur: 28 * camera.zoom,
                      color: NSColor.black.withAlphaComponent(0.16).cgColor)
        ctx.setFillColor(Theme.canvasBackground.cgColor)
        for node in store.document.nodes where visible.contains(node.id) {
            let screen = camera.toScreen(node.frame)
            guard screen.insetBy(dx: -60, dy: -60).intersects(rect) else { continue }
            let radius = 12 * camera.zoom
            ctx.addPath(CGPath(roundedRect: screen, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        setNeedsRedraw()
    }

    // MARK: Animation

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func animateCamera(to target: Camera, duration: CFTimeInterval = 0.38) {
        if reduceMotion {
            cameraAnimation = nil
            store.camera = target
            return
        }
        cameraAnimation = (store.camera, target, CACurrentMediaTime(), duration)
        startDisplayLink()
    }

    func cancelCameraAnimation() { cameraAnimation = nil }

    func animateNodeFrames(to targets: [UUID: CGRect], completion: @escaping () -> Void) {
        let from = Dictionary(targets.keys.compactMap { id in store.node(id).map { (id, $0.frame) } }, uniquingKeysWith: { a, _ in a })
        frameAnimation = (from, targets, CACurrentMediaTime(), reduceMotion ? 0.001 : 0.45, completion)
        startDisplayLink()
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        func ease(_ t: Double) -> CGFloat {
            let t = CGFloat(min(max(t, 0), 1))
            return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        }
        if let animation = cameraAnimation {
            let t = (now - animation.start) / animation.duration
            store.camera = animation.from.interpolated(to: animation.to, t: ease(t), viewSize: bounds.size)
            if t >= 1 { cameraAnimation = nil; store.camera = animation.to }
        }
        if let animation = frameAnimation {
            let t = (now - animation.start) / animation.duration
            let e = ease(t)
            for (id, target) in animation.to {
                guard let start = animation.from[id], let i = store.document.nodeIndex(id) else { continue }
                store.document.nodes[i].frame = CGRect(
                    origin: start.origin.lerp(to: target.origin, e),
                    size: CGSize(width: start.width + (target.width - start.width) * e,
                                 height: start.height + (target.height - start.height) * e))
            }
            layoutNodeViews()
            setNeedsRedraw()
            if t >= 1 {
                frameAnimation = nil
                animation.completion()
            }
        }
        if cameraAnimation == nil, frameAnimation == nil {
            link.invalidate()
            displayLink = nil
        }
    }

    // MARK: Global gestures

    private func installEventMonitors() {
        guard monitors.isEmpty else { return }
        let gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            let consumed = MainActor.assumeIsolated { self.handleGlobalGesture(event) }
            return consumed ? nil : event
        }
        let clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated { self.noteClick(event) }
            return event
        }
        monitors = [gestureMonitor, clickMonitor].compactMap { $0 }
    }

    private func locationIfInside(_ event: NSEvent) -> CGPoint? {
        guard event.window === window else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return nil }
        // Ignore events over the floating SwiftUI chrome.
        if let hit = window?.contentView?.hitTest(event.locationInWindow), !hit.isDescendant(of: self) { return nil }
        return point
    }

    /// Pinch and ⌘-scroll always zoom the canvas, even over a web page; plain scrolling pans
    /// the canvas when zoomed far out or while space is held.
    /// Returns true when the event was consumed by the canvas.
    private func handleGlobalGesture(_ event: NSEvent) -> Bool {
        guard let point = locationIfInside(event) else { return false }
        switch event.type {
        case .magnify:
            cancelCameraAnimation()
            var camera = store.camera
            camera.setZoom(camera.zoom * (1 + event.magnification), anchor: point)
            store.camera = camera
            return true
        case .smartMagnify:
            if let node = nodeView(containing: hitTest(convert(point, to: superview))) {
                store.focusNode(node.nodeID)
            } else {
                store.zoomToFitAll()
            }
            return true
        case .scrollWheel:
            if event.modifierFlags.contains(.command) {
                cancelCameraAnimation()
                let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.08
                var camera = store.camera
                camera.setZoom(camera.zoom * exp(delta), anchor: point)
                store.camera = camera
                return true
            }
            if isSpaceHeld || store.camera.zoom < 0.42 || store.tool.isDrawing || store.tool == .hand {
                panWithScroll(event)
                return true
            }
            return false
        default:
            return false
        }
    }

    override func scrollWheel(with event: NSEvent) {
        panWithScroll(event)
    }

    private func panWithScroll(_ event: NSEvent) {
        cancelCameraAnimation()
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        var dx = event.scrollingDeltaX * scale
        var dy = event.scrollingDeltaY * scale
        if event.modifierFlags.contains(.shift), !event.hasPreciseScrollingDeltas { swap(&dx, &dy) }
        var camera = store.camera
        camera.pan(byScreenDelta: CGPoint(x: dx, y: dy))
        store.camera = camera
    }

    /// Clicking into a web page makes its tab the active one and selects it.
    private func noteClick(_ event: NSEvent) {
        guard let point = locationIfInside(event), let superview else { return }
        let hit = hitTest(convert(point, to: superview))
        guard let nodeView = nodeView(containing: hit) else { return }
        store.activeNodeID = nodeView.nodeID
        if !event.modifierFlags.contains(.shift), store.tool == .select, !(hit is NodeHeaderView) {
            store.selection = [nodeView.nodeID]
        }
        bringToFront(nodeView.nodeID)
    }
}

/// A container whose empty areas let clicks fall through to the canvas.
final class PassthroughView: NSView {
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
}
