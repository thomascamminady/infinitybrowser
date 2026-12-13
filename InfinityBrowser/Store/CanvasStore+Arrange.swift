import AppKit
import CanvasCore

// MARK: - Layout, alignment and camera

extension CanvasStore {
    /// Arranges trees with the configured layout. With tabs selected, only their trees are arranged.
    /// The document gets the final positions right away (one undo step, saved correctly); the
    /// movement on screen is a visual animation.
    func tidyUp(roots explicitRoots: Set<UUID>? = nil, layout override: AppConfig.Layout? = nil) {
        let settings = override ?? config.layout
        let index = document.index
        let roots: Set<UUID>? = explicitRoots ?? (selectedNodeIDs.isEmpty ? nil : Set(selectedNodeIDs.map { index.root(of: $0) }))
        let targets = settings.treeLayout.layout(index, roots: roots)
        guard !targets.isEmpty else { return }
        let oldFrames = Dictionary(targets.keys.compactMap { id in index.byID[id].map { (id, $0.frame) } }, uniquingKeysWith: { a, _ in a })

        perform("Tidy Up") { doc in
            for (id, frame) in targets { if let i = doc.nodeIndex(id) { doc.nodes[i].frame = frame } }
        }
        if settings.animate { canvas?.animateFrames(from: oldFrames, duration: settings.animationDuration) }

        // Keep the tidied trees in view.
        guard settings.followCamera else { return }
        let visible = structure.visibleIDs
        let affected = roots.map { roots in Set(roots.flatMap { [$0] + index.descendants(of: $0) }) }
        let finalFrames = document.nodes.filter { visible.contains($0.id) && (affected?.contains($0.id) ?? true) }.map(\.frame)
        if let finalBounds = finalFrames.unionRect, !camera.visibleWorldRect(viewSize: viewSize).contains(finalBounds) {
            setCamera(fittingCamera(finalBounds, maxZoom: camera.zoom), animated: true)
        }
    }

    /// Switches the layout mode or direction for this one Tidy Up (from the toolbar menu).
    func tidyUp(mode: LayoutMode, direction: LayoutDirection? = nil) {
        var layout = config.layout
        layout.mode = mode
        if let direction { layout.direction = direction }
        tidyUp(layout: layout)
    }

    func align(_ edge: AlignmentEdge) {
        let rects = Dictionary(selection.compactMap { id in bounds(of: id).map { (id, $0) } }, uniquingKeysWith: { a, _ in a })
        let deltas = Arrange.align(rects, to: edge)
        guard !deltas.isEmpty else { return }
        perform("Align") { doc in
            for (id, delta) in deltas { translate([id], by: delta, in: &doc) }
        }
    }

    func distribute(_ axis: Axis) {
        let rects = Dictionary(selection.compactMap { id in bounds(of: id).map { (id, $0) } }, uniquingKeysWith: { a, _ in a })
        let deltas = Arrange.distribute(rects, axis: axis)
        guard !deltas.isEmpty else { return }
        perform("Distribute") { doc in
            for (id, delta) in deltas { translate([id], by: delta, in: &doc) }
        }
    }

    // MARK: Camera

    func zoom(by factor: CGFloat, anchor: CGPoint? = nil, animated: Bool = true) {
        var target = camera
        let anchorPoint = anchor ?? CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        target.setZoom(camera.zoom * factor, anchor: anchorPoint, range: zoomRange)
        setCamera(target, animated: animated)
    }

    // In focus mode the zoom commands zoom the page, as in any browser.
    func zoomIn() {
        if let id = focusModeTabID { return setPageZoom(id, (node(id)?.pageZoom ?? 1) * 1.1) }
        zoom(by: config.camera.zoomStep)
    }

    func zoomOut() {
        if let id = focusModeTabID { return setPageZoom(id, (node(id)?.pageZoom ?? 1) / 1.1) }
        zoom(by: 1 / config.camera.zoomStep)
    }

    func resetZoom() {
        if let id = focusModeTabID { return setPageZoom(id, 1) }
        var target = camera
        target.setZoom(1, anchor: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), range: zoomRange)
        setCamera(target, animated: true)
    }

    func setCamera(_ target: Camera, animated: Bool) {
        if animated, let canvas {
            canvas.animateCamera(to: target, duration: config.camera.flyDuration)
        } else {
            camera = target
        }
    }

    func fittingCamera(_ rect: CGRect, padding: CGFloat? = nil, maxZoom: CGFloat? = nil) -> Camera {
        Camera.fitting(rect, viewSize: viewSize, padding: padding ?? config.camera.fitPadding,
                       maxZoom: min(maxZoom ?? 1, config.camera.maxZoom), minZoom: config.camera.minZoom)
    }

    var contentBounds: CGRect? {
        let visible = structure.visibleIDs
        let rects = document.nodes.filter { visible.contains($0.id) }.map(\.frame) + document.annotations.map(\.bounds)
        return rects.unionRect
    }

    func zoomToFitAll() {
        guard let bounds = contentBounds else { return }
        if isInFocusMode { return exitFocusMode(to: fittingCamera(bounds)) }
        setCamera(fittingCamera(bounds), animated: true)
    }

    func zoomToSelection() {
        guard let bounds = selection.compactMap(bounds(of:)).unionRect else { return zoomToFitAll() }
        if isInFocusMode { return exitFocusMode(to: fittingCamera(bounds)) }
        setCamera(fittingCamera(bounds), animated: true)
    }

    /// Flies the camera so the tab fills the window (up to `camera.focusMaxZoom`).
    func focusNode(_ id: UUID) {
        if focusModeTabID != nil { return switchFocusMode(to: id) }
        guard let node = node(id) else { return }
        selection = [id]
        activeNodeID = id
        canvas?.bringToFront(id)
        let labelSpace = config.tabs.showTitles ? OverlayView.labelHeight + 8 : 0
        setCamera(fittingCamera(node.frame.insetBy(dx: 0, dy: -labelSpace / 2).offsetBy(dx: 0, dy: -labelSpace / 2),
                                padding: config.camera.focusPadding, maxZoom: config.camera.focusMaxZoom), animated: true)
    }

    /// Pans just enough to bring the tab on screen if it isn't already mostly visible.
    func revealNode(_ id: UUID) {
        guard let node = node(id), viewSize.width > 0 else { return }
        let visible = camera.visibleWorldRect(viewSize: viewSize)
        let overlap = visible.intersection(node.frame)
        if !overlap.isNull, overlap.width * overlap.height > 0.6 * node.frame.width * node.frame.height { return }
        let zoom = min(camera.zoom, fittingCamera(node.frame, padding: 60, maxZoom: config.camera.focusMaxZoom).zoom)
        let target = Camera(
            origin: CGPoint(x: node.frame.midX - viewSize.width / 2 / zoom, y: node.frame.midY - viewSize.height / 2 / zoom),
            zoom: zoom
        )
        setCamera(target, animated: true)
    }

    /// Maximizes a tab to exactly fill the window at 100% zoom.
    func fillWindow(with id: UUID) {
        guard let node = node(id), viewSize.width > 200 else { return }
        let size = CGSize(width: max(viewSize.width - 48, config.tabs.minWidth),
                          height: max(viewSize.height - 96, config.tabs.minHeight))
        let frame = CGRect(origin: node.frame.origin, size: size)
        perform("Fill Window") { doc in
            if let i = doc.nodeIndex(id) { doc.nodes[i].frame = frame }
        }
        focusNode(id)
    }
}
