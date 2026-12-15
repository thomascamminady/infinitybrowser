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
    /// While a drawing is dragged or drawn: the tabs it would belong to if dropped now.
    var attachPreview: Set<UUID>?
    var guides: [Guide] = []
    var rubberBand: CGRect?
    var erasing: Set<UUID> = []
    var isSpaceHeld = false
    var lastMouseLocation: CGPoint = .zero
    /// The tab under the pointer (or just beside it), which shows the connection handle.
    var hoveredNodeID: UUID? {
        didSet { if hoveredNodeID != oldValue { overlay.needsDisplay = true } }
    }

    // Inline text editing (see InlineTextEditor).
    var textEditor: InlineTextEditor?
    var editingAnnotationID: UUID?
    var textEditBaseline: CanvasDocument?

    // Focus mode (see CanvasView+Focus).
    var focusTransition: FocusTransition?
    /// Covers the canvas behind a tab while it grows into, or shrinks out of, focus mode.
    let focusBackdrop = NSView()
    /// Pinch accumulated in the current gesture, for entering and leaving focus mode.
    var focusPinch: (id: UUID?, amount: CGFloat, fired: Bool) = (nil, 0, false)

    /// Frames shown on screen while tabs animate. The document already holds the final frames.
    private(set) var displayOverrides: [UUID: CGRect] = [:]
    private let shadowSprite = ShadowSprite()
    private var loadDrainScheduled = false
    /// Tab placeholders left to draw in this frame (see `mayDrawPlaceholder`).
    private var placeholderBudget = 0
    private var placeholderBudgetStart: CFTimeInterval = 0
    private var hibernationTimer: Timer?
    private var visualAnimations: [UUID: VisualAnimation] = [:]
    /// The configuration WebKit handed us for a popup, used for the next tab view created.
    private var pendingPopupConfiguration: WKWebViewConfiguration?
    private(set) var webConfiguration: WKWebViewConfiguration
    /// Private tabs' configuration, and the private session it was made for.
    private var privateConfiguration: (WKWebViewConfiguration, WKWebsiteDataStore)?
    /// Saves and fills in passwords on this window's pages.
    let autofill = PasswordAutoFill()

    private var nextZIndex = 1
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var displayLink: CADisplayLink?
    /// Whether the current scroll gesture pans the canvas or scrolls a page.
    private var scrollLatch = ScrollLatch()
    /// When the pending check that ends overdue animations runs (see `completeExpiredAnimations`).
    private var animationWatchdog: CFTimeInterval = 0
    private var cameraAnimation: (from: Camera, to: Camera, start: CFTimeInterval, duration: CFTimeInterval)?
    private var statsLink: CADisplayLink?
    private(set) var frameTimes = FrameTimer()
    var benchmark: BenchmarkRunner? {
        didSet { updateStatsLink() }
    }

    struct VisualAnimation {
        var from: CGRect
        var to: CGRect
        var start: CFTimeInterval
        var duration: CFTimeInterval
        /// Spawning tabs grow without re-laying out the page: their world size stays final.
        var isSpawn: Bool
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    var config: AppConfig { store.config }

    init(store: CanvasStore) {
        self.store = store
        webConfiguration = NodeView.makeConfiguration(store.config)
        super.init(frame: .zero)
        autofill.canvas = self
        installAutoFill()
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(nodeLayer)
        addSubview(overlay)
        overlay.canvas = self
        focusBackdrop.wantsLayer = true
        focusBackdrop.isHidden = true
        focusBackdrop.setAccessibilityElement(false)
        registerForDraggedTypes([.URL, .string, .fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("Canvas")
        setAccessibilityHelp("Tabs and drawings on an infinite canvas. Press question mark for keyboard shortcuts.")
        store.canvas = self
        DownloadManager.shared.revealWhenDone = store.config.browser.revealDownloads
        syncNodes()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Nothing half-done comes along to (or stays behind from) another window.
        endStaleInteraction()
        releaseSpace()
        completeExpiredAnimations()
        if let window {
            installEventMonitors()
            window.makeFirstResponder(self)
            window.acceptsMouseMovedEvents = true
            updateStatsLink()
            startHibernationTimer()
        } else {
            // Off screen behind another canvas, pages keep going to sleep when idle; a closed
            // canvas stops.
            if store.isClosed {
                hibernationTimer?.invalidate()
                hibernationTimer = nil
            }
            monitors.forEach(NSEvent.removeMonitor)
            monitors.removeAll()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingAreas.isEmpty {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
    }

    override func mouseExited(with event: NSEvent) {
        if case .idle = interaction { hoveredNodeID = nil }
    }

    override func layout() {
        super.layout()
        nodeLayer.frame = bounds
        overlay.frame = bounds
        if store.viewSize != bounds.size { store.viewSize = bounds.size }
        updateFocusBarMetrics()
        layoutNodeViews()
        if window != nil, bounds.width > 0 { store.canvasDidLayout() }
    }

    // MARK: Store callbacks

    func cameraDidChange() {
        layoutNodeViews()
        positionTextEditor()
        AddressSuggestions.shared.reposition()
        setNeedsRedraw()
    }

    func selectionDidChange() {
        for id in store.selectedNodeIDs { bringToFront(id) }
        setNeedsRedraw()
    }

    func toolDidChange() {
        if store.tool != .select, store.tool != .hand { store.selection = [] }
        window?.invalidateCursorRects(for: self)
        overlay.needsDisplay = true
    }

    func setNeedsRedraw() {
        needsDisplay = true
        overlay.needsDisplay = true
        if let minimap = store.minimap, minimap.isShown { minimap.needsDisplay = true }
    }

    /// Hibernates the least recently seen off-screen tabs while more than `tabs.maxLiveTabs` are loaded.
    func enforceLiveTabBudget() {
        let tabs = config.tabs
        guard tabs.maxLiveTabs > 0 else { return }
        let live = nodeViews.values.filter { $0.hasStartedLoading && !$0.isHibernating }
        guard live.count > tabs.maxLiveTabs else { return }
        let kept = store.selection.union([store.activeNodeID].compactMap(\.self))
        let chosen = HibernationPolicy.tabsToHibernate(
            live.map { .init(id: $0.nodeID, lastSeen: $0.lastSeen, onScreen: window != nil && !$0.isHidden && $0.frame.intersects(bounds),
                             pinned: kept.contains($0.nodeID)) },
            maxLive: tabs.maxLiveTabs, minimumAge: tabs.hibernateAfterSeconds, now: CACurrentMediaTime())
        for id in chosen { nodeViews[id]?.hibernate() }
    }

    func startHibernationTimer() {
        guard hibernationTimer == nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.enforceLiveTabBudget() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        hibernationTimer = timer
    }

    /// New tabs get the password script while `passwords.enabled`.
    private func installAutoFill() {
        if config.passwords.enabled { PasswordAutoFill.install(in: webConfiguration, handler: autofill) }
    }

    /// The configuration for a tab's web view: private tabs browse in the private session.
    func configuration(forTab id: UUID) -> WKWebViewConfiguration {
        guard store.isPrivate(id) else { return webConfiguration }
        let dataStore = store.privateDataStore
        if let (configuration, session) = privateConfiguration, session === dataStore { return configuration }
        let configuration = NodeView.makeConfiguration(config, dataStore: dataStore)
        if config.passwords.enabled { PasswordAutoFill.install(in: configuration, handler: autofill) }
        privateConfiguration = (configuration, dataStore)
        return configuration
    }

    /// Whether some tabs are drawn away from their document frames (spawn, tidy-up animations).
    var hasDisplayOverrides: Bool { !displayOverrides.isEmpty }

    /// Re-applies the config to every tab and redraws.
    func applyConfig() {
        webConfiguration = NodeView.makeConfiguration(config)
        privateConfiguration = nil
        installAutoFill()
        for view in nodeViews.values { view.applyConfig(config) }
        DownloadManager.shared.revealWhenDone = config.browser.revealDownloads
        overlay.invalidateLabelCache()
        window?.invalidateCursorRects(for: self)
        updateStatsLink()
        layoutNodeViews()
        setNeedsRedraw()
    }

    // MARK: Node views

    /// Creates, removes and positions node views to match the document.
    func syncNodes() {
        let ids = Set(store.document.nodes.map(\.id))
        for (id, view) in nodeViews where !ids.contains(id) {
            view.teardown()
            view.removeFromSuperview()
            nodeViews[id] = nil
            visualAnimations[id] = nil
            displayOverrides[id] = nil
        }
        for node in store.document.nodes where nodeViews[node.id] == nil {
            let popup = pendingPopupConfiguration
            pendingPopupConfiguration = nil
            addNodeView(NodeView(node: node, canvas: self, configuration: popup ?? configuration(forTab: node.id), isPopup: popup != nil))
        }
        if let hovered = hoveredNodeID, !ids.contains(hovered) { hoveredNodeID = nil }
        layoutNodeViews()
        setNeedsRedraw()
    }

    private func addNodeView(_ view: NodeView) {
        view.zIndex = nextZIndex
        nextZIndex += 1
        nodeViews[view.nodeID] = view
        nodeLayer.addSubview(view)
    }

    /// The frame a tab is drawn at right now (its animated frame while it moves).
    func displayFrame(_ node: BrowserNode) -> CGRect { displayOverrides[node.id] ?? node.frame }

    /// Draws a drawing in world space, carried along with its tab while the tab animates (the
    /// document already has both at their final places).
    func drawAnnotation(_ annotation: Annotation, in ctx: CGContext) {
        let hideText = annotation.id == editingAnnotationID, faded = erasing.contains(annotation.id)
        func movement(_ id: UUID?) -> (from: CGRect, to: CGRect)? {
            guard let id, let node = store.node(id) else { return nil }
            return (node.frame, displayOverrides[id] ?? node.frame)
        }
        guard let tab = annotation.tabID, hasDisplayOverrides,
              annotation.tabIDs.contains(where: { displayOverrides[$0] != nil }) else {
            return AnnotationRenderer.draw(annotation, in: ctx, hideText: hideText, faded: faded)
        }
        let start = movement(tab), end = movement(annotation.endTabID)
        if annotation.endTabID == nil, let start {
            // Shifted rather than rebuilt, so its cached hand-drawn path is reused every frame.
            let offset = Annotation.followingOffset(annotation.bounds.center, from: start.from, to: start.to)
            ctx.saveGState()
            ctx.translateBy(x: offset.x, y: offset.y)
            AnnotationRenderer.draw(annotation, in: ctx, hideText: hideText, faded: faded)
            ctx.restoreGState()
        } else if start != nil || end != nil {
            AnnotationRenderer.draw(annotation.following(start: start, end: end), in: ctx, hideText: hideText, faded: faded)
        } else {
            AnnotationRenderer.draw(annotation, in: ctx, hideText: hideText, faded: faded)
        }
    }

    /// Below this zoom pages are shown as still images: cheap to draw and nothing to read anyway.
    var showsSnapshots: Bool {
        let threshold = config.tabs.snapshotBelowZoom
        return threshold > 0 && store.camera.zoom < threshold && store.environment.allowSnapshots
    }

    /// Positions every tab view. Views well off screen are hidden, which keeps compositing cheap
    /// and lets WebKit throttle them.
    func layoutNodeViews() {
        if let id = store.focusModeTabID, focusTransition == nil { return layoutFocusedTab(id) }
        let start = CACurrentMediaTime()
        let structure = store.structure
        let camera = store.camera
        let tabs = config.tabs
        let margin = max(tabs.lazyLoadMargin, 0)
        let keepAlive = bounds.insetBy(dx: -max(margin, 160), dy: -max(margin, 160))
        let loadArea = bounds.insetBy(dx: -margin, dy: -margin)
        let snapshots = showsSnapshots
        let mayLoad = camera.zoom >= tabs.lazyLoadMinZoom
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let now = CACurrentMediaTime()
        var live = 0, stills = 0
        var placeholdersWaiting = false
        var waiting: [(distance: CGFloat, view: NodeView, url: String)] = []
        for node in store.document.nodes {
            guard let view = nodeViews[node.id] else { continue }
            let frame = displayFrame(node)
            let screen = camera.toScreen(frame)
            let visible = structure.visibleIDs.contains(node.id)
            let shown = visible && screen.intersects(keepAlive) && screen.width >= 3
            if view.isHidden == shown { view.isHidden = !shown }
            if !view.hasStartedLoading, visible, !tabs.lazyLoad || (shown && mayLoad && screen.intersects(loadArea)) {
                waiting.append((screen.center.distance(to: center), view, node.url))
            }
            if let transition = focusTransition, transition.id == node.id {
                placeDuringFocusTransition(view, transition, now: now)
                continue
            }
            guard shown else { continue }
            if screen.intersects(bounds) { view.lastSeen = now }
            let spawning = visualAnimations[node.id]?.isSpawn == true
            view.place(screenFrame: screen, worldSize: spawning ? node.frame.size : frame.size)
            view.header.update(childCount: structure.childCounts[node.id] ?? 0, collapsed: node.isCollapsed)
            view.updateIdentity(label: node.label, color: node.color, title: node.displayTitle)
            view.setSnapshotMode(snapshots)
            if view.placeholderPending { view.refreshPlaceholder() }
            if view.placeholderPending { placeholdersWaiting = true }
            if view.isShowingSnapshot { stills += 1 } else if view.hasStartedLoading { live += 1 }
        }
        if placeholdersWaiting { scheduleLayoutDrain() }
        // Starting a page load costs milliseconds of main-thread time, so only a few start per
        // frame, nearest the center first; the rest follow on the next frames.
        if !waiting.isEmpty {
            waiting.sort { $0.distance < $1.distance }
            for entry in waiting.prefix(tabs.loadsPerFrame) { entry.view.loadIfNeeded(url: entry.url) }
            if waiting.count > tabs.loadsPerFrame { scheduleLayoutDrain() }
        }
        frameTimes.layout.add((CACurrentMediaTime() - start) * 1000)
        frameTimes.liveTabs = live
        frameTimes.snapshotTabs = stills
    }

    /// Another layout pass next frame, for the page loads and placeholders that had to wait.
    private func scheduleLayoutDrain() {
        guard !loadDrainScheduled else { return }
        loadDrainScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
            self?.loadDrainScheduled = false
            self?.layoutNodeViews()
        }
    }

    /// Whether a tab may draw its placeholder now: a few per frame, the rest on the next frames.
    func mayDrawPlaceholder() -> Bool {
        let now = CACurrentMediaTime()
        if now - placeholderBudgetStart > 1.0 / 120 {
            placeholderBudgetStart = now
            placeholderBudget = Self.placeholdersPerFrame
        }
        guard placeholderBudget > 0 else {
            scheduleLayoutDrain()
            return false
        }
        placeholderBudget -= 1
        return true
    }

    static let placeholdersPerFrame = 8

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
        pendingPopupConfiguration = configuration
        let id = store.openChild(of: parent, url: url?.absoluteString ?? "", focus: config.spawn.newWindowLinks)
        pendingPopupConfiguration = nil
        return id.flatMap { nodeViews[$0]?.webView }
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

    /// Saves WebKit's back/forward list and scroll position for the given tabs (all when nil).
    func saveTabStates(for ids: Set<UUID>?, synchronously: Bool = false) {
        guard config.persistence.restoreTabHistory else { return }
        for (id, view) in nodeViews where ids?.contains(id) ?? true {
            if let data = view.interactionStateData() { store.writeTabState(data, for: id, synchronously: synchronously) }
        }
    }

    // MARK: Drawing (background layer)

    override func draw(_ dirtyRect: NSRect) {
        let start = CACurrentMediaTime()
        defer { frameTimes.draw.add((CACurrentMediaTime() - start) * 1000) }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Theme.canvasBackground.setFill()
        dirtyRect.fill()
        // In focus mode a page covers everything; nothing else needs drawing.
        if store.focusModeTabID != nil, focusTransition == nil { return }
        let camera = store.camera
        if store.showGrid { drawGrid(ctx, camera: camera, in: dirtyRect) }
        drawGroups(ctx, camera: camera, in: dirtyRect)

        // Back-layer annotations sit underneath the tabs.
        ctx.saveGState()
        ctx.scaleBy(x: camera.zoom, y: camera.zoom)
        ctx.translateBy(x: -camera.origin.x, y: -camera.origin.y)
        let visibleWorld = camera.toWorld(dirtyRect).insetBy(dx: -50, dy: -50)
        for annotation in store.document.annotations where annotation.layer == .back && annotation.bounds.insetBy(dx: -20, dy: -20).intersects(visibleWorld) && store.isShown(annotation) {
            drawAnnotation(annotation, in: ctx)
        }
        ctx.restoreGState()

        drawEdges(ctx, camera: camera, in: dirtyRect)
        if config.tabs.shadow { drawShadows(ctx, camera: camera, in: dirtyRect) }
    }

    private func drawGrid(_ ctx: CGContext, camera: Camera, in rect: CGRect) {
        let grid = config.grid
        guard grid.style != .none, grid.size > 0 else { return }
        var spacing = grid.size
        while spacing * camera.zoom < max(grid.minScreenSpacing, 4) { spacing *= 4 }
        let world = camera.toWorld(rect)
        let startX = floor(world.minX / spacing) * spacing
        let startY = floor(world.minY / spacing) * spacing
        ctx.setFillColor(Theme.gridDot.cgColor)
        ctx.setStrokeColor(Theme.gridDot.cgColor)
        switch grid.style {
        case .dots:
            let dot = max(1, min(grid.dotSize * 1.25, grid.dotSize * camera.zoom * 1.5))
            var dots: [CGRect] = []
            var y = startY
            while y <= world.maxY, dots.count < 40000 {
                var x = startX
                while x <= world.maxX {
                    let p = camera.toScreen(CGPoint(x: x, y: y))
                    dots.append(CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot))
                    x += spacing
                }
                y += spacing
            }
            ctx.fill(dots)
        case .lines:
            ctx.setLineWidth(max(0.5, min(1, grid.dotSize * 0.6)))
            var x = startX
            while x <= world.maxX {
                let sx = camera.toScreen(CGPoint(x: x, y: 0)).x.rounded() + 0.25
                ctx.move(to: CGPoint(x: sx, y: rect.minY))
                ctx.addLine(to: CGPoint(x: sx, y: rect.maxY))
                x += spacing
            }
            var y = startY
            while y <= world.maxY {
                let sy = camera.toScreen(CGPoint(x: 0, y: y)).y.rounded() + 0.25
                ctx.move(to: CGPoint(x: rect.minX, y: sy))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: sy))
                y += spacing
            }
            ctx.strokePath()
        case .none:
            break
        }
    }

    /// The edges to emphasize: from each selected tab up to its root, and down to its children.
    /// Keyed by child id.
    private func highlightedEdges() -> Set<UUID> {
        guard config.edges.highlightSelection else { return [] }
        let selected = store.selectedNodeIDs
        guard !selected.isEmpty, selected.count <= 50 else { return [] }
        let index = store.document.index
        var result = Set<UUID>()
        for id in selected {
            result.insert(id)
            result.formUnion(index.ancestors(of: id))
            result.formUnion(index.childIDs[id] ?? [])
        }
        return result
    }

    private func drawEdges(_ ctx: CGContext, camera: Camera, in rect: CGRect) {
        let edges = config.edges
        let structure = store.structure
        let routes = store.edgeRoutes
        let highlighted = highlightedEdges()
        let width = max(edges.width * camera.zoom, edges.minScreenWidth)
        let dot = clamp(width * 1.6, 2.5, 5)
        let pad = (width + dot + 12) / camera.zoom
        let cull = camera.toWorld(rect).insetBy(dx: -pad, dy: -pad)
        let toScreen = camera.transform

        // Batched by color: one path per tree color, one for the highlighted path. Routes are in
        // world space and shared with the minimap; the camera transform maps them onto the screen.
        var paths: [String: CGMutablePath] = [:]
        var ends: [String: [CGPoint]] = [:]
        var arrows: [String: [(CGPoint, CGPoint)]] = [:]
        for (child, route) in routes {
            guard route.bounds.intersects(cull) else { continue }
            let key = highlighted.contains(child) ? "!" : (edges.colorByTree ? structure.colors[child] ?? "" : "")
            let path = paths[key] ?? CGMutablePath()
            path.addRoute(route, transform: toScreen)
            paths[key] = path
            if edges.endpointDots { ends[key, default: []] += [camera.toScreen(route.start), camera.toScreen(route.end)] }
            if edges.arrowheads { arrows[key, default: []].append((camera.toScreen(route.end), route.endDirection)) }
        }

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // Draw the highlighted path last so it sits on top.
        for (key, path) in paths.sorted(by: { ($0.key == "!" ? 1 : 0, $0.key) < ($1.key == "!" ? 1 : 0, $1.key) }) {
            let isHighlight = key == "!"
            let color: NSColor = isHighlight ? Theme.accent : (key.isEmpty ? Theme.edge : Theme.treeColor(key))
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            ctx.setLineWidth(isHighlight ? width * 1.5 : width)
            ctx.addPath(path)
            ctx.strokePath()
            let r = isHighlight ? dot * 1.15 : dot
            for p in ends[key] ?? [] { ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
            for (tip, direction) in arrows[key] ?? [] {
                let size = max(width * 4, 9)
                let back = tip - direction * size
                let side = direction.perpendicular * (size * 0.5)
                ctx.move(to: tip)
                ctx.addLine(to: back + side)
                ctx.addLine(to: back - side)
                ctx.closePath()
                ctx.fillPath()
            }
        }
        ctx.restoreGState()
    }

    /// Group regions: a soft tint and a border, outermost first. Titles are drawn by the overlay.
    /// A group's rectangle on screen. Tab titles float above their tabs at a fixed screen size,
    /// so when zoomed out the padding alone can't clear them: the top grows to keep the titles
    /// (and the group's own title pill above them) from overlapping.
    func groupScreenRect(_ world: CGRect, camera: Camera? = nil) -> CGRect {
        let camera = camera ?? store.camera
        var screen = camera.toScreen(world)
        let clearance = OverlayView.labelHeight + 10 - config.groups.padding * camera.zoom
        if clearance > 0 {
            screen.origin.y -= clearance
            screen.size.height += clearance
        }
        return screen
    }

    private func drawGroups(_ ctx: CGContext, camera: Camera, in rect: CGRect) {
        let layout = store.groupLayout
        guard !layout.ordered.isEmpty else { return }
        let settings = config.groups
        ctx.saveGState()
        ctx.setLineWidth(settings.borderWidth)
        for id in layout.ordered {
            guard let world = layout.rects[id], let group = layout.groups[id] else { continue }
            let screen = groupScreenRect(world, camera: camera)
            guard screen.insetBy(dx: -settings.borderWidth, dy: -settings.borderWidth).intersects(rect) else { continue }
            let color = Theme.swatch(group.color)
            let radius = min(settings.cornerRadius * camera.zoom, screen.width / 2, screen.height / 2)
            let path = CGPath(roundedRect: screen, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(color.withAlphaComponent(settings.fillOpacity).cgColor)
            ctx.fillPath()
            if settings.borderWidth > 0 {
                ctx.addPath(path)
                ctx.setStrokeColor(color.withAlphaComponent(settings.borderOpacity).cgColor)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    private func drawShadows(_ ctx: CGContext, camera: Camera, in rect: CGRect) {
        let structure = store.structure
        let tabs = config.tabs
        // Shadows are invisible at tiny sizes.
        guard camera.zoom > 0.08 else { return }
        var rects: [CGRect] = []
        for node in store.document.nodes where structure.visibleIDs.contains(node.id) {
            let screen = camera.toScreen(displayFrame(node))
            guard screen.width > 6, screen.insetBy(dx: -60, dy: -60).intersects(rect) else { continue }
            rects.append(screen)
        }
        let style = ShadowSprite.Style(cornerRadius: tabs.cornerRadius, blur: 28, opacity: tabs.shadowOpacity,
                                       backingScale: window?.backingScaleFactor ?? 2)
        shadowSprite.draw(rects, in: ctx, style: style, zoom: camera.zoom, offset: 6 * camera.zoom)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        overlay.invalidateLabelCache()
        setNeedsRedraw()
    }

    // MARK: Animation

    var reduceMotion: Bool {
        switch config.performance.reduceMotion {
        case .on: true
        case .off: false
        case .system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    func animateCamera(to target: Camera, duration: CFTimeInterval? = nil) {
        let duration = duration ?? config.camera.flyDuration
        if reduceMotion || duration <= 0.01 {
            cameraAnimation = nil
            store.camera = target
            return
        }
        cameraAnimation = (store.camera, target, CACurrentMediaTime(), duration)
        startDisplayLink()
    }

    func cancelCameraAnimation() { cameraAnimation = nil }

    /// Animates tabs on screen from `oldFrames` to their (already final) document frames.
    func animateFrames(from oldFrames: [UUID: CGRect], duration: CFTimeInterval) {
        guard !reduceMotion, duration > 0.01 else { return }
        let now = CACurrentMediaTime()
        for (id, from) in oldFrames {
            guard let target = store.node(id)?.frame, target != from else { continue }
            let current = displayOverrides[id] ?? from
            visualAnimations[id] = VisualAnimation(from: current, to: target, start: now, duration: duration, isSpawn: false)
            displayOverrides[id] = current
        }
        startDisplayLink()
        layoutNodeViews()
        setNeedsRedraw()
    }

    /// A new tab grows out of its parent.
    func animateSpawn(_ id: UUID, from origin: CGRect, duration: CFTimeInterval) {
        guard !reduceMotion, duration > 0.01, let target = store.node(id)?.frame else { return }
        visualAnimations[id] = VisualAnimation(from: origin, to: target, start: CACurrentMediaTime(), duration: duration, isSpawn: true)
        displayOverrides[id] = origin
        nodeViews[id]?.alphaValue = 0
        startDisplayLink()
        layoutNodeViews()
    }

    /// Stops a tab's animation where it is going (when the user grabs it mid-flight).
    func finishAnimation(of id: UUID) {
        guard visualAnimations.removeValue(forKey: id) != nil else { return }
        displayOverrides[id] = nil
        nodeViews[id]?.alphaValue = 1
        layoutNodeViews()
    }

    var isAnimating: Bool { cameraAnimation != nil || !visualAnimations.isEmpty || focusTransition != nil }

    func startDisplayLink() {
        scheduleAnimationWatchdog()
        guard displayLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Ends animations whose time is up. Display frames normally do this, but macOS stops sending
    /// them while the window is hidden, covered, on another Space or behind another canvas, or
    /// while the screen is asleep or locked. A half-finished animation must never stay put: a tab
    /// growing out of its parent is invisible but sits on top of it, and the backdrop behind a tab
    /// entering focus mode blocks clicks to everything else.
    func completeExpiredAnimations(now: CFTimeInterval = CACurrentMediaTime()) {
        var changed = false
        if let animation = cameraAnimation, now - animation.start >= animation.duration {
            cameraAnimation = nil
            store.camera = animation.to
            changed = true
        }
        for (id, animation) in visualAnimations where now - animation.start >= animation.duration {
            visualAnimations[id] = nil
            displayOverrides[id] = nil
            nodeViews[id]?.alphaValue = 1
            changed = true
        }
        if let transition = focusTransition, now - transition.start >= transition.duration {
            finishFocusTransition()
            changed = true
        }
        if changed {
            layoutNodeViews()
            setNeedsRedraw()
        }
        if isAnimating {
            scheduleAnimationWatchdog()
        } else {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    /// Checks shortly after the last running animation should have ended, frames or not.
    private func scheduleAnimationWatchdog() {
        let ends = [cameraAnimation.map { $0.start + $0.duration }, focusTransition.map { $0.start + $0.duration }]
            .compactMap(\.self) + visualAnimations.values.map { $0.start + $0.duration }
        guard let last = ends.max() else { return }
        let due = last + 0.2
        guard due > animationWatchdog || animationWatchdog < CACurrentMediaTime() else { return }
        animationWatchdog = due
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, due - CACurrentMediaTime())) { [weak self] in
            self?.completeExpiredAnimations()
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if let animation = cameraAnimation {
            let t = (now - animation.start) / animation.duration
            if t >= 1 {
                cameraAnimation = nil
                store.camera = animation.to
            } else {
                store.camera = animation.from.interpolated(to: animation.to, t: Easing.inOutCubic(t), viewSize: bounds.size)
            }
        }
        if !visualAnimations.isEmpty {
            for (id, animation) in visualAnimations {
                let t = (now - animation.start) / animation.duration
                if t >= 1 {
                    visualAnimations[id] = nil
                    displayOverrides[id] = nil
                    nodeViews[id]?.alphaValue = 1
                    continue
                }
                let e = animation.isSpawn ? Easing.outBack(t) : Easing.inOutCubic(t)
                let a = animation.from, b = animation.to
                displayOverrides[id] = CGRect(x: a.minX + (b.minX - a.minX) * e, y: a.minY + (b.minY - a.minY) * e,
                                              width: max(1, a.width + (b.width - a.width) * e),
                                              height: max(1, a.height + (b.height - a.height) * e))
                if animation.isSpawn { nodeViews[id]?.alphaValue = min(1, CGFloat(t) * 2.5) }
            }
            layoutNodeViews()
            setNeedsRedraw()
        }
        if focusTransition != nil { stepFocusTransition(now: now) }
        if cameraAnimation == nil, visualAnimations.isEmpty, focusTransition == nil {
            link.invalidate()
            displayLink = nil
        }
    }

    // MARK: Performance statistics

    private func updateStatsLink() {
        let wanted = (config.performance.showHUD || benchmark != nil) && window != nil
        if wanted, statsLink == nil {
            let link = displayLink(target: self, selector: #selector(statsTick(_:)))
            link.add(to: .main, forMode: .common)
            statsLink = link
        } else if !wanted, let link = statsLink {
            link.invalidate()
            statsLink = nil
            if store.stats != RenderStats() { store.stats = RenderStats() }
        }
    }

    @objc private func statsTick(_ link: CADisplayLink) {
        frameTimes.tick(link.timestamp)
        benchmark?.tick(timestamp: link.timestamp)
        if config.performance.showHUD, frameTimes.shouldPublish(link.timestamp) {
            store.stats = frameTimes.snapshot
        }
    }

    func resetFrameStatistics() { frameTimes = FrameTimer() }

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
            let consumed = MainActor.assumeIsolated {
                if self.handleBackForwardButton(event) { return true }
                // The button can't go down twice: a drag still under way lost its mouse-up. End it
                // before this click is routed, or the canvas would take it (and every click after).
                if event.type == .leftMouseDown, event.window === self.window { self.endStaleInteraction() }
                self.noteClick(event)
                return false
            }
            return consumed ? nil : event
        }
        monitors = [gestureMonitor, clickMonitor].compactMap { $0 }
        // Keep tab history fresh whenever the user switches away.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.saveTabStates(for: nil)
                self?.releaseSpace()
            }
        })
        // Space let go in another window or app never reaches this canvas.
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil,
                                                                queue: .main) { [weak self] note in
            let resigned = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let window = self.window, resigned == ObjectIdentifier(window) else { return }
                self.releaseSpace()
            }
        })
    }

    private func locationIfInside(_ event: NSEvent) -> CGPoint? {
        guard event.window === window else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return nil }
        // Ignore events over the floating SwiftUI chrome.
        if let hit = window?.contentView?.hitTest(event.locationInWindow), !hit.isDescendant(of: self) { return nil }
        return point
    }

    /// Below this zoom pages are too small to use, so tabs behave like objects: scrolling pans
    /// the canvas and dragging a page moves its tab.
    var tabsAreObjects: Bool { store.camera.zoom < config.camera.panCanvasBelowZoom || showsSnapshots }

    /// Pinch and ⌘-scroll always zoom the canvas, even over a web page; plain scrolling pans
    /// the canvas when zoomed far out or while space is held.
    /// Returns true when the event was consumed by the canvas.
    private func handleGlobalGesture(_ event: NSEvent) -> Bool {
        guard let point = locationIfInside(event) else { return false }
        if event.type != .scrollWheel || event.phase == .began { store.cancelPeek() }
        if store.focusModeTabID != nil || focusTransition != nil { return handleFocusModeGesture(event) }
        if event.type == .magnify, notePinchIntoTab(event, at: point) { return true }
        switch event.type {
        case .magnify:
            cancelCameraAnimation()
            var camera = store.camera
            camera.setZoom(camera.zoom * (1 + event.magnification * config.camera.pinchSensitivity), anchor: point, range: store.zoomRange)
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
                let raw = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.08
                var camera = store.camera
                camera.setZoom(camera.zoom * exp(raw * config.camera.scrollZoomSensitivity), anchor: point, range: store.zoomRange)
                store.camera = camera
                return true
            }
            let target = scrollLatch.target(at: event.timestamp,
                                            beginsGesture: event.phase.contains(.began) || event.phase.contains(.mayBegin),
                                            hasPhases: !event.phase.isEmpty || !event.momentumPhase.isEmpty) { scrollTarget(at: point) }
            guard target == .canvas else { return false }
            panWithScroll(event)
            return true
        default:
            return false
        }
    }

    /// Where a scroll gesture starting at `point` goes: the page under it if that page can be
    /// scrolled (`camera.pageScrolling`), otherwise the canvas pans.
    func scrollTarget(at point: CGPoint) -> ScrollLatch.Target {
        if isSpaceHeld || tabsAreObjects || store.tool.isDrawing || store.tool == .hand { return .canvas }
        guard let superview else { return .canvas }
        let hit = hitTest(convert(point, to: superview))
        guard let view = nodeView(containing: hit), !(hit?.isDescendant(of: view.header) ?? false) else { return .canvas }
        switch config.camera.pageScrolling {
        case .any: return .page
        case .selected: return store.selection == [view.nodeID] ? .page : .canvas
        }
    }

    /// The mouse's back and forward buttons go back and forward in the tab under the pointer, or
    /// the current one, across pages and tabs like ⌘[ and ⌘].
    private func handleBackForwardButton(_ event: NSEvent) -> Bool {
        guard event.type == .otherMouseDown, event.buttonNumber == 3 || event.buttonNumber == 4,
              let point = locationIfInside(event), let superview else { return false }
        let tab = store.isInFocusMode ? nil : nodeView(containing: hitTest(convert(point, to: superview)))?.nodeID
        if event.buttonNumber == 3 { store.goBack(from: tab) } else { store.goForward(from: tab) }
        return true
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
        store.cancelPeek()
        guard store.focusModeTabID == nil else { return }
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

enum Easing {
    static func inOutCubic(_ t: Double) -> CGFloat {
        let t = CGFloat(min(max(t, 0), 1))
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// Overshoots slightly, then settles: a soft "pop" for new tabs.
    static func outBack(_ t: Double) -> CGFloat {
        let t = CGFloat(min(max(t, 0), 1))
        let c1: CGFloat = 1.1, c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
}

extension CGMutablePath {
    func addRoute(_ route: EdgeRoute, transform: CGAffineTransform = .identity) {
        for element in route.elements {
            switch element {
            case let .move(p): move(to: p, transform: transform)
            case let .line(p): addLine(to: p, transform: transform)
            case let .quad(p, c): addQuadCurve(to: p, control: c, transform: transform)
            case let .curve(p, c1, c2): addCurve(to: p, control1: c1, control2: c2, transform: transform)
            }
        }
    }
}

/// Rolling frame statistics: smoothed values for the HUD, raw samples for the benchmark.
struct FrameTimer {
    struct Series {
        var smoothed: Double = 0
        var samples: [Double] = []

        mutating func add(_ sample: Double) {
            smoothed = smoothed == 0 ? sample : smoothed * 0.9 + sample * 0.1
            samples.append(sample)
            if samples.count > 20000 { samples.removeFirst(samples.count - 20000) }
        }
    }

    var draw = Series()
    var layout = Series()
    var intervals = Series()
    var liveTabs = 0
    var snapshotTabs = 0
    private var lastTimestamp: CFTimeInterval = 0
    private var lastPublish: CFTimeInterval = 0

    mutating func tick(_ timestamp: CFTimeInterval) {
        if lastTimestamp > 0 { intervals.add((timestamp - lastTimestamp) * 1000) }
        lastTimestamp = timestamp
    }

    mutating func shouldPublish(_ timestamp: CFTimeInterval) -> Bool {
        guard timestamp - lastPublish > 0.25 else { return false }
        lastPublish = timestamp
        return true
    }

    var snapshot: RenderStats {
        RenderStats(fps: intervals.smoothed > 0 ? 1000 / intervals.smoothed : 0, drawMilliseconds: draw.smoothed,
                    layoutMilliseconds: layout.smoothed, liveTabs: liveTabs, snapshotTabs: snapshotTabs)
    }
}
