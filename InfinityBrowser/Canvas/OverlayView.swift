import AppKit
import CanvasCore

/// Draws everything that sits on top of the tabs: front-layer annotations, the in-progress
/// drawing, tab title labels, selection outlines, resize handles, smart guides and the rubber band.
/// It never receives mouse events; `CanvasView.hitTest` decides who does.
@MainActor
final class OverlayView: NSView {
    weak var canvas: CanvasView?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static let labelHeight: CGFloat = 22

    /// The clickable title label floating above a tab (screen coordinates).
    static func labelRect(for screenFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX, y: screenFrame.minY - labelHeight - 4, width: max(screenFrame.width, 60), height: labelHeight)
    }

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

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let store = canvas.store
        let camera = store.camera

        // World-space content.
        ctx.saveGState()
        ctx.scaleBy(x: camera.zoom, y: camera.zoom)
        ctx.translateBy(x: -camera.origin.x, y: -camera.origin.y)
        let visibleWorld = camera.toWorld(bounds).insetBy(dx: -50, dy: -50)
        for annotation in store.document.annotations where annotation.layer == .front && annotation.bounds.insetBy(dx: -20, dy: -20).intersects(visibleWorld) {
            AnnotationRenderer.draw(annotation, in: ctx, hideText: annotation.id == canvas.editingAnnotationID,
                                    faded: canvas.erasing.contains(annotation.id))
        }
        if let draft = canvas.draft { AnnotationRenderer.draw(draft, in: ctx) }
        ctx.restoreGState()

        drawLabels(store: store, camera: camera)
        drawSelection(ctx, store: store, camera: camera)

        let accent = NSColor.controlAccentColor
        if let rubber = canvas.rubberBand {
            let rect = camera.toScreen(rubber)
            ctx.setFillColor(accent.withAlphaComponent(0.08).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(accent.withAlphaComponent(0.8).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
        }

        if !canvas.guides.isEmpty {
            ctx.setStrokeColor(NSColor.systemPink.cgColor)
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

    private func drawLabels(store: CanvasStore, camera: Camera) {
        guard let canvas else { return }
        let visible = store.document.visibleNodeIDs
        let childCounts = store.document.childCounts
        for node in store.document.nodes where visible.contains(node.id) {
            let screen = camera.toScreen(node.frame)
            let label = Self.labelRect(for: screen)
            guard label.intersects(bounds), screen.width > 24 else { continue }
            let selected = store.selection.contains(node.id)
            var title = node.displayTitle
            if node.isCollapsed, let count = childCounts[node.id] {
                title += "  ·  \(count) hidden"
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: selected ? .semibold : .medium),
                .foregroundColor: selected ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
                .paragraphStyle: Self.truncatingParagraph,
            ]
            let string = NSAttributedString(string: title, attributes: attributes)
            let icon = canvas.nodeViews[node.id]?.favicon
            let iconWidth: CGFloat = icon == nil ? 0 : 21
            let textWidth = min(ceil(string.size().width), label.width - iconWidth)

            // A pill behind the label keeps it legible where it overlaps another tab.
            let pill = CGRect(x: label.minX - 5, y: label.minY + 1, width: iconWidth + textWidth + 10, height: label.height - 2)
            Theme.canvasBackground.withAlphaComponent(0.88).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6).fill()

            var x = label.minX
            if let icon {
                icon.draw(in: CGRect(x: x, y: label.midY - 8, width: 16, height: 16), from: .zero, operation: .sourceOver,
                          fraction: 1, respectFlipped: true, hints: nil)
                x += iconWidth
            }
            string.draw(with: CGRect(x: x, y: label.minY + 3, width: max(0, textWidth), height: label.height - 3),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private static let truncatingParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }()

    private func drawSelection(_ ctx: CGContext, store: CanvasStore, camera: Camera) {
        guard !store.selection.isEmpty else { return }
        let accent = NSColor.controlAccentColor
        ctx.setStrokeColor(accent.cgColor)

        var all: [CGRect] = []
        for id in store.selection {
            if let node = store.node(id) {
                let rect = camera.toScreen(node.frame).insetBy(dx: -2, dy: -2)
                all.append(rect)
                ctx.setLineWidth(2.5)
                ctx.setLineDash(phase: 0, lengths: [])
                let radius = 12 * camera.zoom + 2
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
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

        if store.tool == .select, let (_, rect) = canvas?.singleSelectionScreenBounds {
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
}
