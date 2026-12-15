import AppKit
import CanvasCore

/// Draws everything that sits on top of the tabs: front-layer annotations, the in-progress
/// drawing, tab title labels, selection outlines, resize handles, the ⊕ connection handle,
/// smart guides and the rubber band. It never receives mouse events; `CanvasView.hitTest`
/// decides who does.
@MainActor
final class OverlayView: NSView {
    weak var canvas: CanvasView?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Laid-out title strings, rebuilt only when a title, selection or the theme changes.
    private struct LabelKey: Hashable { var title: String; var label: String?; var selected: Bool; var active: Bool }
    private struct ChipKey: Hashable { var text: String; var size: CGFloat }
    /// Laid-out tab label chips and group titles.
    private var chipCache: [ChipKey: (string: NSAttributedString, width: CGFloat)] = [:]
    private var labelCache: [UUID: (key: LabelKey, string: NSAttributedString, width: CGFloat)] = [:]

    func invalidateLabelCache() { labelCache.removeAll(); chipCache.removeAll() }

    /// White semibold text for a colored chip (tab labels, group titles).
    private func chip(_ text: String, size: CGFloat) -> (string: NSAttributedString, width: CGFloat) {
        let key = ChipKey(text: text, size: size)
        if let cached = chipCache[key] { return cached }
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: Self.truncatingParagraph,
        ])
        let entry = (string, ceil(string.size().width))
        if chipCache.count > 2000 { chipCache.removeAll() }
        chipCache[key] = entry
        return entry
    }

    // MARK: Groups

    var groupFontSize: CGFloat { canvas?.config.groups.titleFontSize ?? 13 }

    /// The title pill above a group's top-left corner (screen coordinates).
    func groupTitleRect(for groupScreen: CGRect, title: String) -> CGRect {
        let size = groupFontSize
        let height = (size * 1.85).rounded()
        let width = min(chip(title.isEmpty ? "Untitled" : title, size: size).width + 2 * (size * 0.8).rounded(), max(groupScreen.width, 80))
        return CGRect(x: groupScreen.minX, y: groupScreen.minY - height - 6, width: width, height: height)
    }

    private func drawGroupTitles(_ ctx: CGContext, canvas: CanvasView, in dirtyRect: CGRect) {
        let store = canvas.store
        let layout = store.groupLayout
        guard !layout.ordered.isEmpty else { return }
        let camera = store.camera
        let size = groupFontSize
        for id in layout.ordered {
            guard let world = layout.rects[id], let group = layout.groups[id] else { continue }
            let screen = canvas.groupScreenRect(world, camera: camera)
            let pill = groupTitleRect(for: screen, title: group.title)
            guard pill.intersects(dirtyRect), screen.width > 30 else { continue }
            let color = Theme.swatch(group.color)
            let path = CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
            if store.selection.contains(id) {
                ctx.addPath(CGPath(roundedRect: pill.insetBy(dx: -3, dy: -3), cornerWidth: pill.height / 2 + 3,
                                   cornerHeight: pill.height / 2 + 3, transform: nil))
                ctx.setStrokeColor(Theme.accent.cgColor)
                ctx.setLineWidth(2)
                ctx.strokePath()
            }
            let text = chip(group.title.isEmpty ? "Untitled" : group.title, size: size)
            let inset = (size * 0.8).rounded()
            let textHeight = ceil(size * 1.3)
            text.string.draw(with: CGRect(x: pill.minX + inset, y: pill.midY - textHeight / 2, width: pill.width - 2 * inset, height: textHeight),
                             options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    var fontSize: CGFloat { canvas?.config.tabs.titleFontSize ?? 12.5 }
    var labelHeight: CGFloat { (fontSize * 1.75).rounded() }

    /// The clickable title label floating above a tab (screen coordinates).
    func labelRect(for screenFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX, y: screenFrame.minY - labelHeight - 4, width: max(screenFrame.width, 60), height: labelHeight)
    }

    static var labelHeight: CGFloat { (Theme.config.tabs.titleFontSize * 1.75).rounded() }

    static func handleRect(_ handle: ResizeHandle, of rect: CGRect) -> CGRect {
        let size: CGFloat = 9
        let outset = rect.insetBy(dx: -4, dy: -4)
        let point: CGPoint = switch handle {
        case .topLeft: CGPoint(x: outset.minX, y: outset.minY)
        case .topRight: CGPoint(x: outset.maxX, y: outset.minY)
        case .bottomLeft: CGPoint(x: outset.minX, y: outset.maxY)
        case .bottomRight: CGPoint(x: outset.maxX, y: outset.maxY)
        }
        return CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
    }

    static let connectionHandleSize: CGFloat = 24

    /// The ⊕ sits just outside the side where children grow.
    static func connectionHandleRect(for screen: CGRect, direction: LayoutDirection) -> CGRect {
        let s = connectionHandleSize, gap: CGFloat = 14
        let center: CGPoint = switch direction {
        case .right: CGPoint(x: screen.maxX + gap + s / 2, y: screen.midY)
        case .left: CGPoint(x: screen.minX - gap - s / 2, y: screen.midY)
        case .down: CGPoint(x: screen.midX, y: screen.maxY + gap + s / 2)
        case .up: CGPoint(x: screen.midX, y: screen.minY - labelHeight - gap - s / 2)
        }
        return CGRect(x: center.x - s / 2, y: center.y - s / 2, width: s, height: s)
    }

    /// The frame of a tab dropped at `point`, attached by the side facing its parent.
    static func dropFrame(at point: CGPoint, size: CGSize, direction: LayoutDirection) -> CGRect {
        switch direction {
        case .right: CGRect(x: point.x, y: point.y - size.height / 2, width: size.width, height: size.height)
        case .left: CGRect(x: point.x - size.width, y: point.y - size.height / 2, width: size.width, height: size.height)
        case .down: CGRect(x: point.x - size.width / 2, y: point.y, width: size.width, height: size.height)
        case .up: CGRect(x: point.x - size.width / 2, y: point.y - size.height, width: size.width, height: size.height)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let store = canvas.store
        let camera = store.camera

        // World-space content.
        ctx.saveGState()
        ctx.scaleBy(x: camera.zoom, y: camera.zoom)
        ctx.translateBy(x: -camera.origin.x, y: -camera.origin.y)
        let visibleWorld = camera.toWorld(dirtyRect).insetBy(dx: -50, dy: -50)
        for annotation in store.document.annotations where annotation.layer == .front && annotation.bounds.insetBy(dx: -20, dy: -20).intersects(visibleWorld) && store.isShown(annotation) {
            canvas.drawAnnotation(annotation, in: ctx)
        }
        if let draft = canvas.draft { AnnotationRenderer.draw(draft, in: ctx) }
        ctx.restoreGState()

        if canvas.config.tabs.showTitles { drawLabels(canvas: canvas, in: dirtyRect) }
        drawGroupTitles(ctx, canvas: canvas, in: dirtyRect)
        drawAttachments(ctx, canvas: canvas)
        drawSelection(ctx, canvas: canvas)
        drawConnection(ctx, canvas: canvas)

        let accent = Theme.accent
        if let rubber = canvas.rubberBand {
            let rect = camera.toScreen(rubber)
            ctx.setFillColor(accent.withAlphaComponent(0.08).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(accent.withAlphaComponent(0.8).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
        }

        if !canvas.guides.isEmpty {
            ctx.setStrokeColor(Theme.guide.cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            for guide in canvas.guides {
                switch guide.orientation {
                case .vertical:
                    let a = camera.toScreen(CGPoint(x: guide.position, y: guide.start))
                    let b = camera.toScreen(CGPoint(x: guide.position, y: guide.end))
                    ctx.move(to: CGPoint(x: a.x.rounded() + 0.5, y: a.y - 8))
                    ctx.addLine(to: CGPoint(x: b.x.rounded() + 0.5, y: b.y + 8))
                case .horizontal:
                    let a = camera.toScreen(CGPoint(x: guide.start, y: guide.position))
                    let b = camera.toScreen(CGPoint(x: guide.end, y: guide.position))
                    ctx.move(to: CGPoint(x: a.x - 8, y: a.y.rounded() + 0.5))
                    ctx.addLine(to: CGPoint(x: b.x + 8, y: b.y.rounded() + 0.5))
                }
            }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
    }

    // MARK: Labels

    private func drawLabels(canvas: CanvasView, in dirtyRect: CGRect) {
        let store = canvas.store
        let camera = store.camera
        let structure = store.structure
        let colorByTree = canvas.config.edges.colorByTree
        let size = fontSize
        var seen = Set<UUID>()
        for node in store.document.nodes where structure.visibleIDs.contains(node.id) {
            let screen = camera.toScreen(canvas.displayFrame(node))
            guard screen.width > 24 else { continue }
            let label = labelRect(for: screen)
            guard label.intersects(dirtyRect) else { continue }
            seen.insert(node.id)

            let selected = store.selection.contains(node.id)
            var title = node.displayTitle
            if node.isCollapsed, let count = structure.childCounts[node.id] { title += "  ·  \(count) hidden" }
            let key = LabelKey(title: title, label: node.label, selected: selected, active: store.activeNodeID == node.id)
            let entry: (key: LabelKey, string: NSAttributedString, width: CGFloat)
            if let cached = labelCache[node.id], cached.key == key {
                entry = cached
            } else {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: size, weight: selected || key.active ? .semibold : .medium),
                    .foregroundColor: selected ? Theme.accent : (key.active ? NSColor.labelColor : NSColor.secondaryLabelColor),
                    .paragraphStyle: Self.truncatingParagraph,
                ]
                let string = NSAttributedString(string: title, attributes: attributes)
                entry = (key, string, ceil(string.size().width))
                labelCache[node.id] = entry
            }

            let icon = canvas.nodeViews[node.id]?.favicon
            let iconSize = (size * 1.28).rounded()
            // A dot in the tab's own color, or its tree's color on a root with children.
            let dotColor: NSColor? = node.color.flatMap(NSColor.init(hex:))
                ?? (colorByTree && node.parentID == nil && (structure.childCounts[node.id] ?? 0) > 0
                    ? Theme.treeColor(structure.colors[node.id]).withAlphaComponent(1) : nil)
            let tag = node.label.flatMap { $0.isEmpty ? nil : chip($0, size: size - 1) }
            // With a label, the chip itself carries the color.
            let dotSize: CGFloat = dotColor == nil || tag != nil ? 0 : 8
            let tagWidth = tag.map { min($0.width + 12, label.width * 0.6) } ?? 0
            // Opened in the background and not looked at yet: a blue dot first, as in Mail.
            let unreadSize: CGFloat = node.isUnread ? (size * 0.62).rounded() : 0
            let leading = (unreadSize > 0 ? unreadSize + 5 : 0) + (icon == nil ? 0 : iconSize + 5) + (dotSize > 0 ? dotSize + 6 : 0)
                + (tag == nil ? 0 : tagWidth + 6)
            let textWidth = max(0, min(entry.width, label.width - leading))

            // A pill behind the label keeps it legible where it overlaps another tab.
            let pill = CGRect(x: label.minX - 5, y: label.minY + 1, width: leading + textWidth + 10, height: label.height - 2)
            Theme.canvasBackground.withAlphaComponent(0.88).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6).fill()

            var x = label.minX
            if unreadSize > 0 {
                Theme.accent.setFill()
                NSBezierPath(ovalIn: CGRect(x: x, y: label.midY - unreadSize / 2, width: unreadSize, height: unreadSize)).fill()
                x += unreadSize + 5
            }
            if let dotColor, dotSize > 0 {
                dotColor.setFill()
                NSBezierPath(ovalIn: CGRect(x: x, y: label.midY - dotSize / 2, width: dotSize, height: dotSize)).fill()
                x += dotSize + 6
            }
            if let tag {
                let chipRect = CGRect(x: x, y: label.minY + 3, width: tagWidth, height: label.height - 6)
                (dotColor ?? Theme.accent).setFill()
                NSBezierPath(roundedRect: chipRect, xRadius: chipRect.height / 2, yRadius: chipRect.height / 2).fill()
                let textHeight = ceil((size - 1) * 1.3)
                tag.string.draw(with: CGRect(x: chipRect.minX + 6, y: chipRect.midY - textHeight / 2, width: chipRect.width - 12, height: textHeight),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                x += tagWidth + 6
            }
            if let icon {
                icon.draw(in: CGRect(x: x, y: label.midY - iconSize / 2, width: iconSize, height: iconSize), from: .zero,
                          operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                x += iconSize + 5
            }
            let textHeight = ceil(size * 1.3)
            entry.string.draw(with: CGRect(x: x, y: label.midY - textHeight / 2, width: textWidth, height: textHeight),
                              options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if labelCache.count > store.document.nodes.count + 64 {
            let ids = Set(store.document.nodes.map(\.id))
            labelCache = labelCache.filter { ids.contains($0.key) }
        }
    }

    private static let truncatingParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }()

    // MARK: Selection

    private func drawSelection(_ ctx: CGContext, canvas: CanvasView) {
        let store = canvas.store
        guard !store.selection.isEmpty else { return }
        let camera = store.camera
        let accent = Theme.accent
        ctx.setStrokeColor(accent.cgColor)

        var all: [CGRect] = []
        let radius = canvas.config.tabs.cornerRadius * camera.zoom + 2
        for id in store.selection {
            if let node = store.node(id) {
                let rect = camera.toScreen(canvas.displayFrame(node)).insetBy(dx: -2, dy: -2)
                all.append(rect)
                ctx.setLineWidth(2.5)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.strokePath()
            } else if let world = store.groupLayout.rects[id] {
                let rect = canvas.groupScreenRect(world, camera: camera)
                all.append(rect)
                let r = min(canvas.config.groups.cornerRadius * camera.zoom, rect.width / 2, rect.height / 2)
                ctx.setLineWidth(2)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
                ctx.strokePath()
            } else if let annotation = store.annotation(id) {
                let rect = camera.toScreen(annotation.bounds).insetBy(dx: -6, dy: -6)
                all.append(rect)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [5, 3])
                ctx.stroke(rect)
            }
        }
        ctx.setLineDash(phase: 0, lengths: [])

        if store.selection.count > 1, let union = all.unionRect {
            ctx.setLineWidth(1)
            ctx.setStrokeColor(accent.withAlphaComponent(0.5).cgColor)
            ctx.stroke(union.insetBy(dx: -4, dy: -4))
        }

        if store.tool == .select, !canvas.interaction.isActive || isResizing(canvas), let (_, rect) = canvas.singleSelectionScreenBounds {
            for handle in ResizeHandle.allCases {
                let r = Self.handleRect(handle, of: rect)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(r)
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(1.5)
                ctx.stroke(r)
            }
        }
    }

    /// The tabs the selected drawings belong to, or would belong to while one is dragged or drawn:
    /// a dashed outline, so it's clear which tab a drawing moves with.
    private func drawAttachments(_ ctx: CGContext, canvas: CanvasView) {
        let store = canvas.store
        let tabs = canvas.attachPreview ?? Set(store.selectedAnnotations.flatMap(\.tabIDs))
        guard !tabs.isEmpty else { return }
        let camera = store.camera
        let radius = canvas.config.tabs.cornerRadius * camera.zoom + 6
        ctx.saveGState()
        ctx.setStrokeColor(Theme.accent.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        for id in tabs where !store.selection.contains(id) {
            guard let node = store.node(id) else { continue }
            let rect = camera.toScreen(canvas.displayFrame(node)).insetBy(dx: -6, dy: -6)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func isResizing(_ canvas: CanvasView) -> Bool {
        if case .resizing = canvas.interaction { return true }
        return false
    }

    // MARK: Connection handle and drag preview

    private func drawConnection(_ ctx: CGContext, canvas: CanvasView) {
        guard let source = canvas.connectionHandleNodeID, let handle = canvas.connectionHandleRect(for: source),
              let sourceNode = canvas.store.node(source) else { return }
        let camera = canvas.store.camera
        let accent = Theme.accent
        let sourceScreen = camera.toScreen(canvas.displayFrame(sourceNode))

        if case let .connecting(_, _, moved) = canvas.interaction, moved {
            let pointer = canvas.lastMouseLocation
            let target = canvas.connectionTarget(from: source, at: pointer)
            let edges = canvas.config.edges
            var color = accent
            let targetRect: CGRect
            switch target {
            case let .tab(id, valid):
                guard let node = canvas.store.node(id) else { return }
                targetRect = camera.toScreen(canvas.displayFrame(node))
                color = valid ? accent : .systemRed
                let radius = canvas.config.tabs.cornerRadius * camera.zoom + 3
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(3)
                ctx.addPath(CGPath(roundedRect: targetRect.insetBy(dx: -3, dy: -3), cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.strokePath()
                ctx.setFillColor(color.withAlphaComponent(0.08).cgColor)
                ctx.addPath(CGPath(roundedRect: targetRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
            case let .canvas(world):
                // A ghost of the tab that would open here.
                let size = canvas.store.spawnPlanner.childSize(parent: sourceNode.frame, defaultSize: canvas.config.tabs.defaultSize)
                targetRect = camera.toScreen(Self.dropFrame(at: world, size: size, direction: canvas.config.layout.direction))
                let radius = canvas.config.tabs.cornerRadius * camera.zoom
                ctx.setFillColor(accent.withAlphaComponent(0.06).cgColor)
                ctx.addPath(CGPath(roundedRect: targetRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
                ctx.setStrokeColor(accent.withAlphaComponent(0.6).cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [6, 4])
                ctx.addPath(CGPath(roundedRect: targetRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }
            let route = EdgeRouter.route(from: sourceScreen, to: targetRect, style: edges.style, cornerRadius: edges.cornerRadius * camera.zoom,
                                         preferring: canvas.store.edgeAxis)
            let path = CGMutablePath()
            path.addRoute(route)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(2.5)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [7, 5])
            ctx.addPath(path)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(color.cgColor)
            for p in [route.start, route.end] { ctx.fillEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)) }
            return
        }

        // The ⊕ handle, with a short stub tying it to its tab.
        let hovering = handle.insetBy(dx: -5, dy: -5).contains(canvas.lastMouseLocation)
        let side = EdgeRouter.sides(from: sourceScreen, to: handle).start
        let anchor = side.midpoint(of: sourceScreen)
        ctx.setStrokeColor(accent.withAlphaComponent(hovering ? 0.8 : 0.45).cgColor)
        ctx.setLineWidth(2)
        ctx.move(to: anchor)
        ctx.addLine(to: CGPoint(x: handle.midX, y: handle.midY))
        ctx.strokePath()

        let circle = hovering ? handle.insetBy(dx: -2, dy: -2) : handle
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        ctx.setFillColor(accent.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()
        let arm = circle.width * 0.22
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(2)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: circle.midX - arm, y: circle.midY))
        ctx.addLine(to: CGPoint(x: circle.midX + arm, y: circle.midY))
        ctx.move(to: CGPoint(x: circle.midX, y: circle.midY - arm))
        ctx.addLine(to: CGPoint(x: circle.midX, y: circle.midY + arm))
        ctx.strokePath()
    }
}
