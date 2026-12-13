import AppKit
import CanvasCore

// MARK: - Layout, alignment and camera

extension CanvasStore {
    /// Arranges trees into a tidy left-to-right layout. With tabs selected, only their trees are arranged.
    func tidyUp() {
        let selectedRoots: Set<UUID>? = selectedNodeIDs.isEmpty ? nil : Set(selectedNodeIDs.map { id in
            document.ancestors(of: id).last ?? id
        })
        let targets = TreeLayout().layout(document, roots: selectedRoots)
        guard !targets.isEmpty else { return }
        let before = document
        // Keep the tidied trees in view: fit the camera to where the tabs will end up.
        let visible = document.visibleNodeIDs
        let finalFrames = document.nodes.filter { visible.contains($0.id) }.map { targets[$0.id] ?? $0.frame }
        if let finalBounds = finalFrames.unionRect,
           !camera.visibleWorldRect(viewSize: viewSize).contains(finalBounds) {
            setCamera(Camera.fitting(finalBounds, viewSize: viewSize, padding: 80, maxZoom: camera.zoom), animated: true)
        }
        canvas?.animateNodeFrames(to: targets) { [weak self] in
            guard let self else { return }
            for (id, frame) in targets {
                if let i = self.document.nodeIndex(id) { self.document.nodes[i].frame = frame }
            }
            self.commit("Tidy Up", from: before)
        }
    }

    func align(_ edge: AlignmentEdge) {
        let rects = Dictionary(uniqueKeysWithValues: selection.compactMap { id in bounds(of: id).map { (id, $0) } })
        let deltas = Arrange.align(rects, to: edge)
        guard !deltas.isEmpty else { return }
        perform("Align") { doc in
            for (id, delta) in deltas { translate([id], by: delta, in: &doc) }
        }
    }

    func distribute(_ axis: Axis) {
        let rects = Dictionary(uniqueKeysWithValues: selection.compactMap { id in bounds(of: id).map { (id, $0) } })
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
        target.setZoom(camera.zoom * factor, anchor: anchorPoint)
        setCamera(target, animated: animated)
    }

    func resetZoom() {
        var target = camera
        target.setZoom(1, anchor: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
        setCamera(target, animated: true)
    }

    func setCamera(_ target: Camera, animated: Bool) {
        if animated, let canvas {
            canvas.animateCamera(to: target)
        } else {
            camera = target
        }
    }

    var contentBounds: CGRect? {
        let visible = document.visibleNodeIDs
        let rects = document.nodes.filter { visible.contains($0.id) }.map(\.frame) + document.annotations.map(\.bounds)
        return rects.unionRect
    }

    func zoomToFitAll() {
        guard let bounds = contentBounds else { return }
        setCamera(Camera.fitting(bounds, viewSize: viewSize, padding: 80, maxZoom: 1), animated: true)
    }

    func zoomToSelection() {
        guard let bounds = selection.compactMap(bounds(of:)).unionRect else { return zoomToFitAll() }
        setCamera(Camera.fitting(bounds, viewSize: viewSize, padding: 80, maxZoom: 1), animated: true)
    }

    /// Flies the camera so the tab fills the window at up to 100% zoom.
    func focusNode(_ id: UUID) {
        guard let node = node(id) else { return }
        selection = [id]
        activeNodeID = id
        let padding: CGFloat = 36
        setCamera(Camera.fitting(node.frame.insetBy(dx: 0, dy: -12), viewSize: viewSize, padding: padding, maxZoom: 1), animated: true)
    }

    /// Pans just enough to bring the tab on screen if it isn't already mostly visible.
    func revealNode(_ id: UUID) {
        guard let node = node(id) else { return }
        let visible = camera.visibleWorldRect(viewSize: viewSize)
        let overlap = visible.intersection(node.frame)
        if !overlap.isNull, overlap.width * overlap.height > 0.6 * node.frame.width * node.frame.height { return }
        let zoom = min(camera.zoom, Camera.fitting(node.frame, viewSize: viewSize, padding: 60, maxZoom: 1).zoom)
        let target = Camera(
            origin: CGPoint(x: node.frame.midX - viewSize.width / 2 / zoom, y: node.frame.midY - viewSize.height / 2 / zoom),
            zoom: zoom
        )
        setCamera(target, animated: true)
    }

    /// Maximizes a tab to exactly fill the window at 100% zoom.
    func fillWindow(with id: UUID) {
        guard let node = node(id), viewSize.width > 200 else { return }
        let size = CGSize(width: max(viewSize.width - 48, BrowserNode.minimumSize.width),
                          height: max(viewSize.height - 96, BrowserNode.minimumSize.height))
        let frame = CGRect(origin: node.frame.origin, size: size)
        perform("Fill Window") { doc in
            if let i = doc.nodeIndex(id) { doc.nodes[i].frame = frame }
        }
        focusNode(id)
    }
}
