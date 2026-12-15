import CanvasCore
import SwiftUI

/// A bird's-eye view of every tab and drawing, hosted in a floating panel.
/// Click to fly there, drag to pan, scroll to zoom, double-click a tab to focus it.
struct MinimapView: View {
    @Bindable var store: CanvasStore
    @State private var hovering = false

    var body: some View {
        let settings = store.config.minimap
        MinimapRepresentable(store: store)
            .frame(width: settings.width, height: settings.height)
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button { store.setMinimapShown(false) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .background(.regularMaterial, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Hide Minimap" + (store.keyBindings.keys(forCanvasAction: "toggleMinimap").first.map { " (\($0.description))" } ?? ""))
                    .accessibilityLabel("Hide Minimap")
                    .padding(4)
                    .transition(.opacity)
                }
            }
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
            .floatingPanel()
            .opacity(settings.opacity)
            .opacity(settings.visibility == .auto && !store.minimapNeeded ? 0 : 1)
            .allowsHitTesting(settings.visibility != .auto || store.minimapNeeded)
            .animation(.easeOut(duration: 0.2), value: store.minimapNeeded)
    }
}

struct MinimapRepresentable: NSViewRepresentable {
    let store: CanvasStore

    func makeNSView(context: Context) -> MinimapNSView {
        let view = MinimapNSView(store: store)
        store.minimap = view
        return view
    }

    func updateNSView(_ nsView: MinimapNSView, context: Context) {
        nsView.needsDisplay = true
    }
}

/// Draws the minimap with Core Graphics.
///
/// Tabs, edges and drawings are rendered once into a cached bitmap and reused while the camera moves;
/// each frame only adds the viewport, highlights and the hover title, so panning stays cheap
/// however many tabs there are.
@MainActor
final class MinimapNSView: NSView {
    let store: CanvasStore
    private var frozen: MinimapProjection?
    private var drag: (mode: DragMode, start: CGPoint, moved: Bool)?
    private var hoveredID: UUID? { didSet { if hoveredID != oldValue { needsDisplay = true } } }
    private var caches: [Layer: ContentCache] = [:]

    private enum DragMode { case grab(offset: CGPoint), jump }

    /// Drawings change rarely and are the most expensive to rasterize, so they get their own
    /// bitmap that survives tab moves.
    private enum Layer { case drawings, tabs }

    /// Static minimap content and what it was drawn from.
    private struct ContentCache {
        var image: CGImage
        var revision: Int
        var projection: MinimapProjection
        var scale: CGFloat
        var dark: Bool
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(store: CanvasStore) {
        self.store = store
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Minimap")
        setAccessibilityHelp("Overview of the canvas. Click to move there, scroll to zoom.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// False while `visibility: "auto"` has faded the minimap out; it then skips redrawing.
    var isShown: Bool {
        window != nil && (store.config.minimap.visibility != .auto || store.minimapNeeded)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        caches = [:]
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingAreas.isEmpty {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
    }

    var projection: MinimapProjection {
        if let frozen { return frozen }
        let viewport = store.camera.visibleWorldRect(viewSize: store.viewSize)
        return MinimapProjection(content: store.contentBounds ?? .null, viewport: viewport, size: bounds.size, padding: 8)
    }

    private func frame(of node: BrowserNode, in projection: MinimapProjection) -> CGRect {
        projection.toMinimap(store.canvas?.displayFrame(node) ?? node.frame)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 0 else { return }
        let projection = projection
        let accent = Theme.accent

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.clip()

        // Drawings, edges and tabs, from the caches when they still fit.
        let animating = store.canvas?.hasDisplayOverrides ?? false
        var layers: [ContentCache] = []
        if store.config.minimap.showDrawings, !store.document.annotations.isEmpty,
           let drawings = content(.drawings, revision: store.annotationRevision, animating: false, for: projection) {
            layers.append(drawings)
        }
        if let tabs = content(.tabs, revision: store.revision, animating: animating, for: projection) { layers.append(tabs) }
        for content in layers {
            let rect = projection.toMinimap(content.projection.world)
            ctx.saveGState()
            ctx.interpolationQuality = .medium
            // Bitmaps draw bottom-up; this view is flipped.
            ctx.translateBy(x: 0, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(content.image, in: CGRect(x: rect.minX, y: 0, width: rect.width, height: rect.height))
            ctx.restoreGState()
        }

        // Selection, the active tab and the hovered tab change without invalidating the cache.
        let doc = store.document
        let structure = store.structure
        if !store.selection.isEmpty {
            let path = CGMutablePath()
            var labels: [(CGRect, String)] = []
            for node in doc.nodes where store.selection.contains(node.id) && structure.visibleIDs.contains(node.id) {
                let r = frame(of: node, in: projection)
                path.addRect(r.insetBy(dx: -0.25, dy: -0.25))
                if r.width > 46, r.height > 12 { labels.append((r, node.displayTitle)) }
            }
            ctx.setFillColor(accent.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            if store.config.minimap.showLabels, labels.count <= 64 {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 8.5, weight: .medium), .foregroundColor: NSColor.white,
                ]
                for (r, title) in labels {
                    NSAttributedString(string: title, attributes: attributes)
                        .draw(with: r.insetBy(dx: 2, dy: 1), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                }
            }
        }
        for id in [store.activeNodeID, hoveredID].compactMap(\.self) {
            guard let node = store.node(id), structure.visibleIDs.contains(id) else { continue }
            ctx.setStrokeColor((id == hoveredID ? accent : NSColor.labelColor.withAlphaComponent(0.7)).cgColor)
            ctx.setLineWidth(1.25)
            ctx.stroke(frame(of: node, in: projection).insetBy(dx: -1.5, dy: -1.5))
        }

        // Everything outside the viewport is dimmed.
        let viewport = projection.toMinimap(store.camera.visibleWorldRect(viewSize: store.viewSize))
        let shade = CGMutablePath()
        shade.addRect(bounds)
        shade.addRoundedRect(in: viewport.intersection(bounds.insetBy(dx: -2, dy: -2)), cornerWidth: 2, cornerHeight: 2)
        ctx.addPath(shade)
        ctx.setFillColor(NSColor.black.withAlphaComponent(effectiveAppearance.isDark ? 0.22 : 0.07).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(1.5)
        ctx.addPath(CGPath(roundedRect: viewport, cornerWidth: 2, cornerHeight: 2, transform: nil))
        ctx.strokePath()

        // Unread tabs: a dot on the corner of each, on top of everything and ringed so it shows on
        // any tree color or selection. Drawn every frame: it changes without a new layout.
        ctx.setFillColor(accent.cgColor)
        ctx.setStrokeColor(NSColor.windowBackgroundColor.cgColor)
        ctx.setLineWidth(1.5)
        for node in doc.nodes where node.isUnread && structure.visibleIDs.contains(node.id) {
            let r = frame(of: node, in: projection)
            let d: CGFloat = 5
            let dot = CGRect(x: r.minX - d / 2 + 1, y: r.minY - d / 2 + 1, width: d, height: d)
            ctx.addEllipse(in: dot)
            ctx.drawPath(using: .fillStroke)
        }

        // Title of the tab under the pointer.
        if let id = hoveredID, let node = store.node(id) {
            let text = NSAttributedString(string: node.displayTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ])
            let width = min(ceil(text.size().width) + 12, bounds.width - 8)
            let pill = CGRect(x: 4, y: bounds.height - 22, width: width, height: 18)
            ctx.setFillColor(Theme.canvasBackground.withAlphaComponent(0.92).cgColor)
            ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.fillPath()
            text.draw(with: pill.insetBy(dx: 6, dy: 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        ctx.restoreGState()
    }

    /// A cached layer, re-rendered when what it shows changed or the zoom drifted too far from it.
    private func content(_ layer: Layer, revision: Int, animating: Bool, for projection: MinimapProjection) -> ContentCache? {
        let scale = window?.backingScaleFactor ?? 2
        let dark = effectiveAppearance.isDark
        if let cache = caches[layer], !animating, cache.revision == revision, cache.scale == scale, cache.dark == dark,
           cache.projection.size == projection.size {
            // Shrinking the bitmap stays sharp; enlarging it would blur, so re-render then.
            let ratio = projection.scale / cache.projection.scale
            if ratio <= 1.001, ratio > 0.8 { return cache }
        }
        let width = Int((bounds.width * scale).rounded(.up)), height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Draw top-down like the view.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch layer {
            case .drawings: drawDrawings(in: ctx, projection: projection)
            case .tabs: drawTabs(in: ctx, projection: projection)
            }
        }
        NSGraphicsContext.current = previous
        guard let image = ctx.makeImage() else { return nil }
        let fresh = ContentCache(image: image, revision: revision, projection: projection, scale: scale, dark: dark)
        caches[layer] = fresh
        return fresh
    }

    /// Drawings, faintly, simplified to a few segments each.
    private func drawDrawings(in ctx: CGContext, projection: MinimapProjection) {
        ctx.setLineWidth(1)
        ctx.setLineJoin(.round)
        for annotation in store.document.annotations where store.isShown(annotation) {
            ctx.setStrokeColor(Theme.color(annotation.style.strokeColor).withAlphaComponent(0.45).cgColor)
            if annotation.kind.isLinear, annotation.points.count > 1 {
                let step = max(1, annotation.points.count / 24)
                ctx.move(to: projection.toMinimap(annotation.points[0]))
                for i in stride(from: step, to: annotation.points.count, by: step) {
                    ctx.addLine(to: projection.toMinimap(annotation.points[i]))
                }
                ctx.addLine(to: projection.toMinimap(annotation.points[annotation.points.count - 1]))
                ctx.strokePath()
            } else {
                let r = projection.toMinimap(annotation.bounds)
                if annotation.kind == .ellipse { ctx.strokeEllipse(in: r) } else { ctx.stroke(r) }
            }
        }
    }

    /// Edges and tabs, batched into one path per color.
    private func drawTabs(in ctx: CGContext, projection: MinimapProjection) {
        let settings = store.config.minimap
        let doc = store.document
        let structure = store.structure

        // Groups, as tinted regions underneath.
        let groups = store.groupLayout
        for id in groups.ordered {
            guard let world = groups.rects[id], let group = groups.groups[id] else { continue }
            let r = projection.toMinimap(world)
            let color = Theme.swatch(group.color)
            let path = CGPath(roundedRect: r, cornerWidth: min(4, r.width / 4, r.height / 4), cornerHeight: min(4, r.width / 4, r.height / 4), transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(color.withAlphaComponent(0.14).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(color.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }

        if settings.showEdges {
            // The same routes, colors, dots and arrowheads as on the canvas, scaled down (with a
            // minimum width so they stay visible).
            let edges = store.config.edges
            let scale = projection.scale
            let width = min(max(edges.width * scale, 1), 2.5)
            let dot = min(max(width * 1.2, 1.1), 2.2)
            let transform = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -projection.world.minX, y: -projection.world.minY)
            var paths: [String: CGMutablePath] = [:]
            var ends: [String: [CGPoint]] = [:]
            var arrows: [String: [(CGPoint, CGPoint)]] = [:]
            for (child, route) in store.edgeRoutes {
                let key = settings.colorByTree ? structure.colors[child] ?? "" : ""
                let path = paths[key] ?? CGMutablePath()
                path.addRoute(route, transform: transform)
                paths[key] = path
                if edges.endpointDots { ends[key, default: []] += [projection.toMinimap(route.start), projection.toMinimap(route.end)] }
                if edges.arrowheads { arrows[key, default: []].append((projection.toMinimap(route.end), route.endDirection)) }
            }
            ctx.saveGState()
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for (key, path) in paths {
                let color = (key.isEmpty ? Theme.edge : Theme.treeColor(key)).cgColor
                ctx.setStrokeColor(color)
                ctx.setFillColor(color)
                ctx.addPath(path)
                ctx.strokePath()
                for p in ends[key] ?? [] { ctx.fillEllipse(in: CGRect(x: p.x - dot, y: p.y - dot, width: 2 * dot, height: 2 * dot)) }
                for (tip, direction) in arrows[key] ?? [] {
                    let size = max(width * 3.5, 4)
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

        var fills: [String: CGMutablePath] = [:]
        var labels: [(CGRect, String)] = []
        for node in doc.nodes where structure.visibleIDs.contains(node.id) {
            let r = frame(of: node, in: projection)
            let key = node.color ?? (settings.colorByTree ? structure.colors[node.id] ?? "" : "")
            let path = fills[key] ?? CGMutablePath()
            let radius = min(2, r.width / 4, r.height / 4)
            if radius >= 1 {
                path.addRoundedRect(in: r.insetBy(dx: -0.25, dy: -0.25), cornerWidth: radius, cornerHeight: radius)
            } else {
                path.addRect(r.insetBy(dx: -0.25, dy: -0.25))
            }
            fills[key] = path
            if settings.showLabels, r.width > 46, r.height > 12 { labels.append((r, node.displayName)) }
        }
        for (key, path) in fills {
            let color = key.isEmpty ? NSColor.labelColor.withAlphaComponent(0.3) : Theme.treeColor(key).withAlphaComponent(0.55)
            ctx.setFillColor(color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .medium),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(0.85),
        ]
        for (r, title) in labels {
            NSAttributedString(string: title, attributes: attributes)
                .draw(with: r.insetBy(dx: 2, dy: 1), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    /// The tab under a minimap point.
    private func node(at point: CGPoint, in projection: MinimapProjection) -> UUID? {
        let structure = store.structure
        return store.document.nodes.reversed().first {
            structure.visibleIDs.contains($0.id) && projection.toMinimap($0.frame).insetBy(dx: -2, dy: -2).contains(point)
        }?.id
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        hoveredID = node(at: convert(event.locationInWindow, from: nil), in: projection)
    }

    override func mouseExited(with event: NSEvent) { hoveredID = nil }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let projection = projection
        if event.clickCount == 2, let id = node(at: point, in: projection) {
            store.focusNode(id)
            return
        }
        frozen = projection
        store.canvas?.cancelCameraAnimation()
        let viewport = projection.toMinimap(store.camera.visibleWorldRect(viewSize: store.viewSize))
        if viewport.contains(point) {
            drag = (.grab(offset: point - viewport.center), point, false)
        } else {
            drag = (.jump, point, false)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag, let frozen else { return }
        let point = convert(event.locationInWindow, from: nil)
        if point.distance(to: drag.start) > 2 { drag.moved = true }
        self.drag = drag
        guard drag.moved else { return }
        let center: CGPoint = switch drag.mode {
        case let .grab(offset): point - offset
        case .jump: point
        }
        store.camera = frozen.camera(centeredAt: center, zoom: store.camera.zoom, viewSize: store.viewSize)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil; frozen = nil; needsDisplay = true }
        guard let drag, let frozen, !drag.moved, case .jump = drag.mode else { return }
        // A click flies there.
        store.setCamera(frozen.camera(centeredAt: drag.start, zoom: store.camera.zoom, viewSize: store.viewSize), animated: true)
    }

    override func scrollWheel(with event: NSEvent) {
        let raw = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.08
        store.canvas?.cancelCameraAnimation()
        store.zoom(by: exp(raw * store.config.camera.scrollZoomSensitivity), animated: false)
    }
}

/// ⌘K quick switcher: fuzzy-find a tab by title or address and fly to it.
struct TabSwitcher: View {
    @Bindable var store: CanvasStore
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var highlighted = 0
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool

    var body: some View {
        let family = familyFirst()
        let results = family.results
        ZStack(alignment: .top) {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }

            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search tabs by title, address or page text…", text: $query, selection: $selection)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17))
                        .focused($focused)
                        .onSubmit { open(results) }
                        .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(results.count - 1, 0)); return .handled }
                        .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                        .onKeyPress(.escape) { isPresented = false; return .handled }
                }
                .padding(14)

                if !results.isEmpty { Divider() }

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.node.id) { index, result in
                            let node = result.node
                            Button { store.openSearchResult(result.match); isPresented = false } label: {
                                HStack(spacing: 10) {
                                    let relation = family.relation[node.id]
                                    Image(systemName: relation.map(Self.symbol) ?? (node.parentID == nil ? "square.on.square" : "arrow.turn.down.right"))
                                        .foregroundStyle(relation == nil || relation == .recent ? Color.secondary : Color.accentColor)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 6) {
                                            if let label = node.label, !label.isEmpty {
                                                Text(label)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(node.color.flatMap { NSColor(hex: $0) }.map(Color.init(nsColor:)) ?? Color.accentColor))
                                            }
                                            Text(node.displayTitle).lineLimit(1)
                                            if node.isUnread { UnreadDot() }
                                        }
                                        Text(node.url.isEmpty ? "New Tab" : node.url)
                                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                        if let snippet = result.match.snippet {
                                            Text(Self.highlighted(snippet))
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                                .padding(.top, 2)
                                        }
                                    }
                                    Spacer()
                                    if let relation {
                                        Text(Self.name(relation))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8)
                                    .fill(index == highlighted ? Color.accentColor.opacity(0.18) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 560)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .padding(.top, 90)
        }
        .onAppear { focused = true; highlighted = 0; takeTypeAhead() }
        .onChange(of: query) { highlighted = 0 }
        .onChange(of: store.switcherTypeAhead) { takeTypeAhead() }
        // Focusing the field selects its text; keep typed-ahead text and type after it instead.
        .onChange(of: focused) { if focused { selection = TextSelection(insertionPoint: query.endIndex) } }
        .onDisappear { store.switcherTypeAhead = "" }
    }

    /// How a tab listed before anything is typed relates to the current one.
    enum Relation: Equatable {
        case recent
        case family(CanvasStore.Relation)
    }

    /// Before anything is typed: the tab you were just on (so ⌘K Return goes back to it), the
    /// current tab's parent, children and siblings, then the other tabs you were on recently.
    private func familyFirst() -> (results: [(node: BrowserNode, match: TabSearch.Match)], relation: [UUID: Relation]) {
        let all = store.searchTabs(query)
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return (Array(all.prefix(12)), [:]) }
        let order = Self.emptyQueryOrder(recent: store.recentTabs, relatives: store.relatives(of: store.currentTab))
        let byID = Dictionary(all.map { ($0.node.id, $0) }, uniquingKeysWith: { a, _ in a })
        let first = order.compactMap { byID[$0.id] }
        let listed = Set(order.map(\.id))
        let rest = all.filter { !listed.contains($0.node.id) && $0.node.id != store.currentTab }
        return (Array((first + rest).prefix(12)), Dictionary(order.map { ($0.id, $0.relation) }, uniquingKeysWith: { a, _ in a }))
    }

    /// The tabs listed first, in order: the last tab you were on, the family, up to four more recent
    /// tabs. A recent tab that is also a relative is named as the relative.
    static func emptyQueryOrder(recent: [UUID], relatives: [(id: UUID, relation: CanvasStore.Relation)]) -> [(id: UUID, relation: Relation)] {
        let family = Dictionary(relatives.map { ($0.id, $0.relation) }, uniquingKeysWith: { a, _ in a })
        func tagged(_ id: UUID) -> (id: UUID, relation: Relation) { (id, family[id].map(Relation.family) ?? .recent) }
        var order: [(id: UUID, relation: Relation)] = []
        var listed: Set<UUID> = []
        func add(_ id: UUID) { if listed.insert(id).inserted { order.append(tagged(id)) } }
        recent.first.map(add)
        relatives.forEach { add($0.id) }
        recent.dropFirst().prefix(4).forEach(add)
        return order
    }

    static func symbol(_ relation: Relation) -> String {
        switch relation {
        case .recent: "clock.arrow.circlepath"
        case .family(.parent): "arrow.up.left"
        case .family(.child): "arrow.down.right"
        case .family(.sibling): "arrow.left.arrow.right"
        }
    }

    static func name(_ relation: Relation) -> String {
        switch relation {
        case .recent: "Recent"
        case .family(.parent): "Parent"
        case .family(.child): "Child"
        case .family(.sibling): "Sibling"
        }
    }

    private func takeTypeAhead() {
        guard !store.switcherTypeAhead.isEmpty else { return }
        query += store.switcherTypeAhead
        store.switcherTypeAhead = ""
        selection = TextSelection(insertionPoint: query.endIndex)
        focused = true
    }

    private func open(_ results: [(node: BrowserNode, match: TabSearch.Match)]) {
        guard results.indices.contains(highlighted) else { return }
        store.openSearchResult(results[highlighted].match)
        isPresented = false
    }

    /// The snippet with the matched words in bold.
    static func highlighted(_ snippet: TabSearch.Snippet) -> AttributedString {
        var text = AttributedString(snippet.text)
        let characters = text.characters
        guard snippet.match.lowerBound >= 0, snippet.match.upperBound <= characters.count else { return text }
        let start = characters.index(characters.startIndex, offsetBy: snippet.match.lowerBound)
        let end = characters.index(start, offsetBy: snippet.match.count)
        text[start ..< end].font = .system(size: 11.5, weight: .semibold)
        text[start ..< end].foregroundColor = .primary
        return text
    }
}
